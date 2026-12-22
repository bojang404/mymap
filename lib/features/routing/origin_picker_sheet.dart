import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';

import '../../core/config/app_preferences.dart';
import '../../core/db/app_database.dart';
import '../../core/search/smart_search_helper.dart';

enum RouteOriginKind { gps, homeBase, custom }

class RouteOriginChoice {
  const RouteOriginChoice({
    required this.kind,
    required this.label,
    required this.lat,
    required this.lng,
  });

  final RouteOriginKind kind;
  final String label;
  final double lat;
  final double lng;
}

/// Reusable modal sheet to pick a starting point for multi-stop / mission routing:
/// 1. Current GPS position
/// 2. Home Base (e.g. ศาลจังหวัดพล / Office)
/// 3. Custom point searched offline (village, landmark, saved house pin, or lat/lng)
class OriginPickerSheet extends StatefulWidget {
  const OriginPickerSheet({
    super.key,
    required this.db,
    this.currentGpsLat,
    this.currentGpsLng,
  });

  final AppDatabase db;
  final double? currentGpsLat;
  final double? currentGpsLng;

  static Future<RouteOriginChoice?> show(
    BuildContext context, {
    required AppDatabase db,
    double? currentGpsLat,
    double? currentGpsLng,
  }) {
    return showModalBottomSheet<RouteOriginChoice>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => OriginPickerSheet(
        db: db,
        currentGpsLat: currentGpsLat,
        currentGpsLng: currentGpsLng,
      ),
    );
  }

  @override
  State<OriginPickerSheet> createState() => _OriginPickerSheetState();
}

class _OriginPickerSheetState extends State<OriginPickerSheet> {
  final _searchCtrl = TextEditingController();
  bool _locatingGps = false;
  bool _searching = false;
  List<RouteOriginChoice> _results = const [];

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickCurrentGps() async {
    if (widget.currentGpsLat != null && widget.currentGpsLng != null) {
      Navigator.of(context).pop(
        RouteOriginChoice(
          kind: RouteOriginKind.gps,
          label: 'ตำแหน่งปัจจุบัน (GPS)',
          lat: widget.currentGpsLat!,
          lng: widget.currentGpsLng!,
        ),
      );
      return;
    }
    setState(() => _locatingGps = true);
    try {
      final enabled = await Geolocator.isLocationServiceEnabled();
      if (!enabled) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('กรุณาเปิด GPS บนมือถือ')),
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
          timeLimit: Duration(seconds: 8),
        ),
      );
      if (!mounted) return;
      Navigator.of(context).pop(
        RouteOriginChoice(
          kind: RouteOriginKind.gps,
          label: 'ตำแหน่งปัจจุบัน (GPS)',
          lat: pos.latitude,
          lng: pos.longitude,
        ),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('จับตำแหน่ง GPS ไม่สำเร็จ: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _locatingGps = false);
    }
  }

  Future<void> _runSearch(String raw) async {
    final q = raw.trim();
    if (q.isEmpty) {
      setState(() => _results = const []);
      return;
    }

    final direct = SmartSearchHelper.parseDirectCoordinates(q);
    if (direct != null) {
      setState(() {
        _results = [
          RouteOriginChoice(
            kind: RouteOriginKind.custom,
            label: 'พิกัด ${direct.lat.toStringAsFixed(5)}, ${direct.lng.toStringAsFixed(5)}',
            lat: direct.lat,
            lng: direct.lng,
          ),
        ];
      });
      return;
    }

    setState(() => _searching = true);
    try {
      final pins = await widget.db.searchPins(q, limit: 5);
      final lms = await widget.db.searchLandmarks(
        q,
        nearLat: widget.currentGpsLat ?? AppPreferences.homeBaseLat,
        nearLng: widget.currentGpsLng ?? AppPreferences.homeBaseLng,
        limit: 8,
      );
      if (!mounted) return;
      setState(() {
        _results = [
          ...pins.map(
            (p) => RouteOriginChoice(
              kind: RouteOriginKind.custom,
              label:
                  'บ้านเลขที่ ${p.houseNo}${p.moo.isNotEmpty ? ' ม.${p.moo}' : ''}${p.subdistrict.isNotEmpty ? ' ต.${p.subdistrict}' : ''}',
              lat: p.lat,
              lng: p.lng,
            ),
          ),
          ...lms.map(
            (lm) => RouteOriginChoice(
              kind: RouteOriginKind.custom,
              label: lm.name,
              lat: lm.lat,
              lng: lm.lng,
            ),
          ),
        ];
      });
    } finally {
      if (mounted) setState(() => _searching = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.82),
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
            Text(
              'เลือกจุดเริ่มต้นเส้นทาง',
              style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                ActionChip(
                  avatar: _locatingGps
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.my_location, size: 17, color: Color(0xFF1565C0)),
                  label: const Text('ตำแหน่งปัจจุบัน (GPS)'),
                  onPressed: _locatingGps ? null : _pickCurrentGps,
                ),
                ActionChip(
                  avatar: const Icon(Icons.account_balance, size: 17, color: Colors.indigo),
                  label: Text(AppPreferences.homeBaseName),
                  onPressed: () => Navigator.of(context).pop(
                    RouteOriginChoice(
                      kind: RouteOriginKind.homeBase,
                      label: AppPreferences.homeBaseName,
                      lat: AppPreferences.homeBaseLat,
                      lng: AppPreferences.homeBaseLng,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _searchCtrl,
              decoration: InputDecoration(
                hintText: 'ค้นหาจุดเริ่มต้นเอง (หมู่บ้าน, ตำบล, ปั๊ม, บ้านเลขที่, หรือ lat, lng)...',
                prefixIcon: const Icon(Icons.search, size: 19),
                suffixIcon: _searchCtrl.text.isNotEmpty
                    ? IconButton(
                        icon: const Icon(Icons.clear, size: 18),
                        onPressed: () {
                          _searchCtrl.clear();
                          setState(() => _results = const []);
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
            const SizedBox(height: 6),
            Flexible(
              child: _results.isEmpty
                  ? Padding(
                      padding: const EdgeInsets.symmetric(vertical: 16),
                      child: Text(
                        _searchCtrl.text.trim().isEmpty
                            ? 'แตะเลือก "ตำแหน่งปัจจุบัน", "${AppPreferences.homeBaseName}" หรือพิมพ์ค้นหาจุดเริ่มต้นที่ต้องการ'
                            : 'ไม่พบสถานที่ที่ตรงกัน',
                        textAlign: TextAlign.center,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    )
                  : ListView.separated(
                      shrinkWrap: true,
                      itemCount: _results.length,
                      separatorBuilder: (_, __) => const Divider(height: 1),
                      itemBuilder: (ctx, i) {
                        final item = _results[i];
                        return ListTile(
                          dense: true,
                          leading: const Icon(Icons.place_outlined, color: Colors.teal),
                          title: Text(item.label, maxLines: 2, overflow: TextOverflow.ellipsis),
                          subtitle: Text(
                            '${item.lat.toStringAsFixed(5)}, ${item.lng.toStringAsFixed(5)}',
                            style: const TextStyle(fontSize: 11.5),
                          ),
                          trailing: const Icon(Icons.chevron_right, size: 18),
                          onTap: () => Navigator.of(ctx).pop(item),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
