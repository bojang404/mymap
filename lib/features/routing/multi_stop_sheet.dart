import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';

import '../../core/db/app_database.dart';
import '../../core/io/google_maps_io_service.dart';
import '../../core/routing/route_service.dart';
import 'origin_picker_sheet.dart';

class MultiStopPlanResult {
  const MultiStopPlanResult({
    required this.orderedPins,
    required this.originLat,
    required this.originLng,
    required this.totalDistanceKm,
    required this.totalMinutes,
  });

  final List<HousePin> orderedPins;
  final double originLat;
  final double originLng;
  final double totalDistanceKm;
  final int totalMinutes;
}

/// Sheet for selecting up to 10 pending houses, optimizing the visit order by
/// nearest-neighbor, and launching Google Maps multi-stop or drawing on the map.
class MultiStopSheet extends StatefulWidget {
  const MultiStopSheet({
    super.key,
    required this.db,
    this.initialOriginLat,
    this.initialOriginLng,
    this.onImportExcel,
  });

  final AppDatabase db;
  final double? initialOriginLat;
  final double? initialOriginLng;
  final VoidCallback? onImportExcel;

  static Future<MultiStopPlanResult?> show(
    BuildContext context, {
    required AppDatabase db,
    double? initialOriginLat,
    double? initialOriginLng,
    VoidCallback? onImportExcel,
  }) {
    return showModalBottomSheet<MultiStopPlanResult>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => MultiStopSheet(
        db: db,
        initialOriginLat: initialOriginLat,
        initialOriginLng: initialOriginLng,
        onImportExcel: onImportExcel,
      ),
    );
  }

  @override
  State<MultiStopSheet> createState() => _MultiStopSheetState();
}

class _MultiStopSheetState extends State<MultiStopSheet> {
  final _routeService = RouteService();
  final _mapsIo = GoogleMapsIoService();
  final Set<String> _selectedIds = {};

  List<HousePin> _pendingPins = const [];
  bool _loading = true;
  double _originLat = 15.89;
  double _originLng = 102.63;
  String _originLabel = 'ตำแหน่งปัจจุบัน (GPS)';

  @override
  void initState() {
    super.initState();
    _originLat = widget.initialOriginLat ?? 15.89;
    _originLng = widget.initialOriginLng ?? 102.63;
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      // Best-effort GPS for accurate nearest-stop sorting
      try {
        final enabled = await Geolocator.isLocationServiceEnabled();
        if (enabled) {
          final perm = await Geolocator.checkPermission();
          if (perm == LocationPermission.always || perm == LocationPermission.whileInUse) {
            final pos = await Geolocator.getCurrentPosition(
              locationSettings: const LocationSettings(
                accuracy: LocationAccuracy.medium,
                timeLimit: Duration(seconds: 6),
              ),
            );
            _originLat = pos.latitude;
            _originLng = pos.longitude;
          }
        }
      } catch (_) {}

      final allActive = await widget.db.getAllActivePins();
      final pending = allActive.where((p) => p.visitStatus == 'PENDING_VISIT').toList();
      pending.sort((a, b) {
        final da = RouteService.haversineKm(_originLat, _originLng, a.lat, a.lng);
        final db = RouteService.haversineKm(_originLat, _originLng, b.lat, b.lng);
        return da.compareTo(db);
      });

      if (!mounted) return;
      setState(() {
        _pendingPins = pending;
        // Pre-select up to 5 nearest pending houses for one-tap convenience
        _selectedIds
          ..clear()
          ..addAll(pending.take(5).map((e) => e.id));
      });
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  ({List<HousePin> ordered, double totalDistanceKm, int totalMinutes}) _computePlan() {
    final chosen = _pendingPins.where((p) => _selectedIds.contains(p.id)).toList();
    return _routeService.optimizeMultiStop<HousePin>(
      stops: chosen,
      startLat: _originLat,
      startLng: _originLng,
      latOf: (p) => p.lat,
      lngOf: (p) => p.lng,
    );
  }

  @override
  Widget build(BuildContext context) {
    final plan = _computePlan();
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.85,
      minChildSize: 0.5,
      maxChildSize: 0.95,
      builder: (ctx, scrollCtrl) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'จัดลำดับเยี่ยมบ้านหลายหลัง (สูงสุด 10 จุด)',
                    style: Theme.of(ctx).textTheme.titleMedium,
                  ),
                ),
                if (widget.onImportExcel != null)
                  FilledButton.tonalIcon(
                    onPressed: () {
                      Navigator.of(ctx).pop();
                      widget.onImportExcel!();
                    },
                    icon: const Icon(Icons.table_view_outlined, size: 17),
                    label: const Text('นำเข้า Excel', style: TextStyle(fontSize: 12)),
                    style: FilledButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                ActionChip(
                  avatar: const Icon(Icons.trip_origin, size: 15, color: Colors.teal),
                  label: Text('เริ่ม: $_originLabel', style: const TextStyle(fontSize: 12)),
                  visualDensity: VisualDensity.compact,
                  onPressed: () async {
                    final picked = await OriginPickerSheet.show(
                      context,
                      db: widget.db,
                      currentGpsLat: widget.initialOriginLat,
                      currentGpsLng: widget.initialOriginLng,
                    );
                    if (picked != null && mounted) {
                      setState(() {
                        _originLat = picked.lat;
                        _originLng = picked.lng;
                        _originLabel = picked.label;
                        _pendingPins.sort((a, b) {
                          final da = RouteService.haversineKm(_originLat, _originLng, a.lat, a.lng);
                          final db = RouteService.haversineKm(_originLat, _originLng, b.lat, b.lng);
                          return da.compareTo(db);
                        });
                      });
                    }
                  },
                ),
                Chip(label: Text('เลือกแล้ว ${_selectedIds.length}/10 หลัง')),
                if (plan.ordered.isNotEmpty)
                  Chip(
                    label: Text(
                      'รวม ~${plan.totalDistanceKm.toStringAsFixed(1)} กม. · ~${plan.totalMinutes} นาที',
                    ),
                  ),
                ActionChip(
                  label: const Text('เลือก 8 หลังใกล้สุด'),
                  onPressed: () {
                    setState(() {
                      _selectedIds
                        ..clear()
                        ..addAll(_pendingPins.take(8).map((e) => e.id));
                    });
                  },
                ),
              ],
            ),
            const Divider(height: 16),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : _pendingPins.isEmpty
                      ? const Center(child: Text('ไม่มีหมุดที่รอเยี่ยม (PENDING_VISIT) ในเครื่อง'))
                      : ListView.builder(
                          controller: scrollCtrl,
                          itemCount: _pendingPins.length,
                          itemBuilder: (context, idx) {
                            final pin = _pendingPins[idx];
                            final selected = _selectedIds.contains(pin.id);
                            final orderNum = plan.ordered.indexWhere((e) => e.id == pin.id);
                            final distKm = RouteService.haversineKm(_originLat, _originLng, pin.lat, pin.lng);
                            return CheckboxListTile(
                              dense: true,
                              value: selected,
                              onChanged: (v) {
                                setState(() {
                                  if (v == true) {
                                    if (_selectedIds.length < 10) _selectedIds.add(pin.id);
                                  } else {
                                    _selectedIds.remove(pin.id);
                                  }
                                });
                              },
                              secondary: orderNum >= 0
                                  ? CircleAvatar(
                                      radius: 13,
                                      child: Text('${orderNum + 1}', style: const TextStyle(fontSize: 12)),
                                    )
                                  : null,
                              title: Text(
                                'บ้านเลขที่ ${pin.houseNo}${pin.moo.isNotEmpty ? ' ม.${pin.moo}' : ''}',
                              ),
                              subtitle: Text(
                                'ต.${pin.subdistrict} อ.${pin.district} · ห่าง ${distKm.toStringAsFixed(1)} กม.',
                              ),
                            );
                          },
                        ),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: plan.ordered.isEmpty
                        ? null
                        : () {
                            Navigator.of(ctx).pop(
                              MultiStopPlanResult(
                                orderedPins: plan.ordered,
                                originLat: _originLat,
                                originLng: _originLng,
                                totalDistanceKm: plan.totalDistanceKm,
                                totalMinutes: plan.totalMinutes,
                              ),
                            );
                          },
                    icon: const Icon(Icons.alt_route, size: 18),
                    label: const Text('วาดบนแผนที่'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: FilledButton.icon(
                    onPressed: plan.ordered.isEmpty
                        ? null
                        : () {
                            _mapsIo.openMultiStopInGoogleMaps(
                              stops: plan.ordered.map((p) => (p.lat, p.lng)).toList(),
                              originLat: _originLat,
                              originLng: _originLng,
                            );
                          },
                    icon: const Icon(Icons.navigation, size: 18),
                    label: const Text('นำทางหลายจุด Maps'),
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
