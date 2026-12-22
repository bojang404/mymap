import 'package:flutter/material.dart';

import '../../core/config/app_preferences.dart';
import '../../core/db/app_database.dart';
import '../../core/io/google_maps_io_service.dart';
import '../../core/routing/mission_queue_service.dart';
import '../../core/routing/route_service.dart';
import 'origin_picker_sheet.dart';

/// Interactive manager for the active Mission Queue:
/// - Quick-insert nearest Gas Station / 7-Eleven / Restaurant / Cafe as next stop
/// - Search & add any HousePin or PlaceLandmark offline
/// - Reorder stops up/down, delete stops, or re-optimize nearest order from GPS
/// - Launch remaining stops in Google Maps Multi-Stop
class MissionQueueSheet extends StatefulWidget {
  const MissionQueueSheet({
    super.key,
    required this.db,
    required this.stops,
    required this.currentIndex,
    required this.originLat,
    required this.originLng,
  });

  final AppDatabase db;
  final List<MissionStop> stops;
  final int currentIndex;
  final double originLat;
  final double originLng;

  static Future<({List<MissionStop> stops, int currentIndex})?> show(
    BuildContext context, {
    required AppDatabase db,
    required List<MissionStop> stops,
    required int currentIndex,
    required double originLat,
    required double originLng,
  }) {
    return showModalBottomSheet<({List<MissionStop> stops, int currentIndex})>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => MissionQueueSheet(
        db: db,
        stops: stops,
        currentIndex: currentIndex,
        originLat: originLat,
        originLng: originLng,
      ),
    );
  }

  @override
  State<MissionQueueSheet> createState() => _MissionQueueSheetState();
}

class _MissionQueueSheetState extends State<MissionQueueSheet> {
  final _mapsIo = GoogleMapsIoService();
  final _searchCtrl = TextEditingController();
  late List<MissionStop> _stops;
  late int _currentIndex;
  late double _originLat;
  late double _originLng;
  String _originLabel = 'ตำแหน่งปัจจุบัน (GPS)';
  List<MissionStop> _searchResults = const [];
  bool _searching = false;

  @override
  void initState() {
    super.initState();
    _stops = List<MissionStop>.from(widget.stops);
    _currentIndex = widget.currentIndex.clamp(0, _stops.isEmpty ? 0 : _stops.length - 1);
    _originLat = widget.originLat;
    _originLng = widget.originLng;
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _quickAddNearest({
    required String label,
    String query = '',
    String? category,
  }) async {
    final hits = await widget.db.searchLandmarks(
      query,
      category: category,
      nearLat: widget.originLat,
      nearLng: widget.originLng,
      limit: 5,
    );
    if (!mounted) return;
    if (hits.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('ไม่พบ$labelใกล้ตำแหน่งปัจจุบัน')),
      );
      return;
    }
    final stop = MissionStop.fromLandmark(hits.first);
    setState(() {
      final insertAt = _currentIndex.clamp(0, _stops.length);
      _stops.insert(insertAt, stop);
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('แทรกจุดแวะถัดไป: ${stop.label}')),
    );
  }

  Future<void> _runSearch(String raw) async {
    final q = raw.trim();
    if (q.isEmpty) {
      setState(() => _searchResults = const []);
      return;
    }
    setState(() => _searching = true);
    try {
      final pins = await widget.db.searchPins(q, limit: 4);
      final lms = await widget.db.searchLandmarks(
        q,
        nearLat: widget.originLat,
        nearLng: widget.originLng,
        limit: 5,
      );
      if (!mounted) return;
      setState(() {
        _searchResults = [
          ...pins.map(MissionStop.fromHousePin),
          ...lms.map(MissionStop.fromLandmark),
        ];
      });
    } finally {
      if (mounted) setState(() => _searching = false);
    }
  }

  void _moveStop(int from, int to) {
    if (to < _currentIndex || to >= _stops.length) return;
    setState(() {
      final item = _stops.removeAt(from);
      _stops.insert(to, item);
    });
  }

  void _removeStop(int idx) {
    setState(() {
      _stops.removeAt(idx);
      if (_stops.isEmpty) {
        _currentIndex = 0;
      } else if (_currentIndex >= _stops.length) {
        _currentIndex = _stops.length - 1;
      }
    });
  }

  void _reoptimizeNearest() {
    setState(() {
      _stops = MissionQueueService.reorderNearestFrom(
        _stops,
        _currentIndex,
        _originLat,
        _originLng,
      );
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('จัดเรียงลำดับจาก "$_originLabel" ใกล้ → ไกลใหม่แล้ว')),
    );
  }

  IconData _stopIcon(MissionStop s) {
    if (s.isHousePin) return Icons.home;
    return switch (s.category) {
      'fuel' => Icons.local_gas_station,
      'market' => Icons.storefront,
      'restaurant' => Icons.restaurant,
      'cafe' => Icons.local_cafe,
      'hospital' => Icons.local_hospital,
      _ => Icons.place,
    };
  }

  @override
  Widget build(BuildContext context) {
    final remaining = _stops.isEmpty ? const <MissionStop>[] : _stops.sublist(_currentIndex);
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.85,
      ),
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          16,
          0,
          16,
          MediaQuery.of(context).viewInsets.bottom + 14,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Icon(Icons.alt_route, color: Colors.teal),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'จัดการคิวภารกิจ (${remaining.length} จุดที่เหลือ)',
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                  ),
                ),
                TextButton(
                  onPressed: () => Navigator.of(context).pop((
                    stops: _stops,
                    currentIndex: _currentIndex,
                  )),
                  child: const Text('ตกลง'),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Row(
              children: [
                const Icon(Icons.trip_origin, size: 15, color: Colors.teal),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    'จุดเริ่มต้น: $_originLabel',
                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                TextButton(
                  style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
                  onPressed: () async {
                    final picked = await OriginPickerSheet.show(
                      context,
                      db: widget.db,
                      currentGpsLat: widget.originLat,
                      currentGpsLng: widget.originLng,
                    );
                    if (picked != null && mounted) {
                      setState(() {
                        _originLat = picked.lat;
                        _originLng = picked.lng;
                        _originLabel = picked.label;
                      });
                    }
                  },
                  child: const Text('เปลี่ยนจุดเริ่ม', style: TextStyle(fontSize: 12)),
                ),
              ],
            ),
            Text('แทรกจุดแวะพักใกล้สุด (เป็นจุดถัดไปทันที)',
                style: Theme.of(context).textTheme.labelMedium),
            const SizedBox(height: 6),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  ActionChip(
                    avatar: const Icon(Icons.local_gas_station, size: 16, color: Colors.deepOrange),
                    label: const Text('+ ปั๊มน้ำมัน', style: TextStyle(fontSize: 12)),
                    visualDensity: VisualDensity.compact,
                    onPressed: () => _quickAddNearest(label: 'ปั๊มน้ำมัน', category: 'fuel'),
                  ),
                  const SizedBox(width: 6),
                  ActionChip(
                    avatar: const Icon(Icons.storefront, size: 16, color: Colors.green),
                    label: const Text('+ 7-Eleven', style: TextStyle(fontSize: 12)),
                    visualDensity: VisualDensity.compact,
                    onPressed: () =>
                        _quickAddNearest(label: '7-Eleven', query: '7-Eleven', category: 'market'),
                  ),
                  const SizedBox(width: 6),
                  ActionChip(
                    avatar: const Icon(Icons.restaurant, size: 16, color: Colors.redAccent),
                    label: const Text('+ ร้านอาหาร', style: TextStyle(fontSize: 12)),
                    visualDensity: VisualDensity.compact,
                    onPressed: () => _quickAddNearest(label: 'ร้านอาหาร', category: 'restaurant'),
                  ),
                  const SizedBox(width: 6),
                  ActionChip(
                    avatar: const Icon(Icons.local_cafe, size: 16, color: Colors.brown),
                    label: const Text('+ คาเฟ่', style: TextStyle(fontSize: 12)),
                    visualDensity: VisualDensity.compact,
                    onPressed: () => _quickAddNearest(label: 'คาเฟ่', category: 'cafe'),
                  ),
                  const SizedBox(width: 6),
                  ActionChip(
                    avatar: const Icon(Icons.account_balance, size: 16, color: Colors.indigo),
                    label: Text('+ กลับ${AppPreferences.homeBaseName}', style: const TextStyle(fontSize: 12)),
                    visualDensity: VisualDensity.compact,
                    onPressed: () {
                      setState(() {
                        _stops.add(
                          MissionStop(
                            id: 'home_base_${DateTime.now().millisecondsSinceEpoch}',
                            kind: MissionStopKind.waypoint,
                            label: AppPreferences.homeBaseName,
                            subtitle: 'จุดฐาน / สำนักงาน',
                            lat: AppPreferences.homeBaseLat,
                            lng: AppPreferences.homeBaseLng,
                            category: 'government',
                          ),
                        );
                      });
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text('เพิ่มจุดหมายปลายทางกลับ: ${AppPreferences.homeBaseName}')),
                      );
                    },
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _searchCtrl,
              decoration: InputDecoration(
                hintText: 'ค้นหาจุดแวะเพิ่ม (บ้านเลขที่, ปั๊ม, 7-11, วัด, สถานที่)...',
                prefixIcon: const Icon(Icons.search, size: 19),
                suffixIcon: _searchCtrl.text.isNotEmpty
                    ? IconButton(
                        icon: const Icon(Icons.clear, size: 18),
                        onPressed: () {
                          _searchCtrl.clear();
                          setState(() => _searchResults = const []);
                        },
                      )
                    : null,
                border: const OutlineInputBorder(),
                isDense: true,
              ),
              onChanged: _runSearch,
            ),
            if (_searching)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 6),
                child: LinearProgressIndicator(minHeight: 2),
              ),
            if (_searchResults.isNotEmpty) ...[
              const SizedBox(height: 6),
              Container(
                constraints: const BoxConstraints(maxHeight: 160),
                decoration: BoxDecoration(
                  color: Colors.teal.shade50,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: Colors.teal.shade200),
                ),
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: _searchResults.length,
                  separatorBuilder: (_, __) => const Divider(height: 1),
                  itemBuilder: (_, i) {
                    final item = _searchResults[i];
                    return ListTile(
                      dense: true,
                      leading: Icon(_stopIcon(item), size: 18, color: Colors.teal.shade800),
                      title: Text(item.label, style: const TextStyle(fontSize: 13)),
                      subtitle: Text(item.subtitle, style: const TextStyle(fontSize: 11)),
                      trailing: const Icon(Icons.add_circle, color: Colors.teal),
                      onTap: () {
                        setState(() {
                          _stops.add(item);
                          _searchCtrl.clear();
                          _searchResults = const [];
                        });
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text('เพิ่ม "${item.label}" เข้าคิวแล้ว')),
                        );
                      },
                    );
                  },
                ),
              ),
            ],
            const SizedBox(height: 8),
            const Divider(height: 1),
            Flexible(
              child: remaining.isEmpty
                  ? const Center(
                      child: Padding(
                        padding: EdgeInsets.all(24),
                        child: Text('ไม่มีจุดหมายเหลือในคิวแล้ว'),
                      ),
                    )
                  : ListView.separated(
                      shrinkWrap: true,
                      itemCount: remaining.length,
                      separatorBuilder: (_, __) => const Divider(height: 1),
                      itemBuilder: (_, offset) {
                        final absIdx = _currentIndex + offset;
                        final s = _stops[absIdx];
                        final distKm = RouteService.haversineKm(
                          widget.originLat,
                          widget.originLng,
                          s.lat,
                          s.lng,
                        );
                        final isCurrent = offset == 0;
                        return ListTile(
                          dense: true,
                          contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                          leading: CircleAvatar(
                            radius: 16,
                            backgroundColor: isCurrent
                                ? Colors.teal
                                : s.isHousePin
                                    ? Colors.blue.shade50
                                    : Colors.orange.shade50,
                            child: Icon(
                              _stopIcon(s),
                              size: 16,
                              color: isCurrent
                                  ? Colors.white
                                  : s.isHousePin
                                      ? Colors.blue.shade700
                                      : Colors.deepOrange,
                            ),
                          ),
                          title: Text(
                            '${offset + 1}. ${s.label}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontWeight: isCurrent ? FontWeight.bold : FontWeight.w600,
                              fontSize: 13.5,
                            ),
                          ),
                          subtitle: Text(
                            '${s.subtitle} • ${distKm < 1 ? '${(distKm * 1000).round()} ม.' : '${distKm.toStringAsFixed(1)} กม.'}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 11.5),
                          ),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              IconButton(
                                tooltip: 'เลื่อนขึ้น',
                                visualDensity: VisualDensity.compact,
                                padding: EdgeInsets.zero,
                                constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                                icon: const Icon(Icons.arrow_upward, size: 17),
                                onPressed: offset > 0 ? () => _moveStop(absIdx, absIdx - 1) : null,
                              ),
                              IconButton(
                                tooltip: 'เลื่อนลง',
                                visualDensity: VisualDensity.compact,
                                padding: EdgeInsets.zero,
                                constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                                icon: const Icon(Icons.arrow_downward, size: 17),
                                onPressed: absIdx + 1 < _stops.length
                                    ? () => _moveStop(absIdx, absIdx + 1)
                                    : null,
                              ),
                              IconButton(
                                tooltip: 'ลบจุดนี้',
                                visualDensity: VisualDensity.compact,
                                padding: EdgeInsets.zero,
                                constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                                icon: const Icon(Icons.close, size: 17, color: Colors.redAccent),
                                onPressed: () => _removeStop(absIdx),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                OutlinedButton.icon(
                  onPressed: remaining.length >= 2 ? _reoptimizeNearest : null,
                  icon: const Icon(Icons.auto_fix_high, size: 17),
                  label: const Text('เรียงใหม่', style: TextStyle(fontSize: 12.5)),
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: remaining.isEmpty
                        ? null
                        : () => _mapsIo.shareMultiStopRoute(
                              stops: remaining
                                  .map((s) => (label: s.label, lat: s.lat, lng: s.lng))
                                  .toList(),
                              originLat: _originLat,
                              originLng: _originLng,
                            ),
                    icon: const Icon(Icons.share_outlined, size: 17),
                    label: Text(
                      remaining.length > 10 ? 'แชร์ลิงก์ (${(remaining.length / 10).ceil()} ชุด)' : 'แชร์ลิงก์',
                      style: const TextStyle(fontSize: 12.5),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: FilledButton.icon(
                    onPressed: remaining.isEmpty ? null : () => _openInGoogleMaps(remaining),
                    icon: const Icon(Icons.map_outlined, size: 17),
                    label: const Text('Google Maps', style: TextStyle(fontSize: 12.5)),
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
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

  Future<void> _openInGoogleMaps(List<MissionStop> remaining) async {
    if (remaining.length <= 10) {
      await _mapsIo.openMultiStopInGoogleMaps(
        stops: remaining.map((s) => (s.lat, s.lng)).toList(),
        originLat: _originLat,
        originLng: _originLng,
      );
      return;
    }
    final totalChunks = (remaining.length / 10).ceil();
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'เลือกชุดเส้นทาง Google Maps (สูงสุด 10 จุด/ชุด)',
                style: Theme.of(ctx).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 8),
              for (var c = 0; c < totalChunks; c++)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: CircleAvatar(child: Text('${c + 1}')),
                  title: Text(
                    'ชุดที่ ${c + 1}: จุดที่ ${c * 10 + 1} – ${(c + 1) * 10 > remaining.length ? remaining.length : (c + 1) * 10}',
                  ),
                  subtitle: Text(
                    remaining[c * 10].label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  trailing: const Icon(Icons.open_in_new, size: 18),
                  onTap: () {
                    Navigator.of(ctx).pop();
                    final start = c * 10;
                    final end = (start + 10 > remaining.length) ? remaining.length : start + 10;
                    final slice = remaining.sublist(start, end);
                    final oLat = c == 0 ? _originLat : remaining[start - 1].lat;
                    final oLng = c == 0 ? _originLng : remaining[start - 1].lng;
                    _mapsIo.openMultiStopInGoogleMaps(
                      stops: slice.map((s) => (s.lat, s.lng)).toList(),
                      originLat: oLat,
                      originLng: oLng,
                    );
                  },
                ),
            ],
          ),
        ),
      ),
    );
  }
}
