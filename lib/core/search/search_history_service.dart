import 'dart:convert';

import '../db/app_database.dart';

enum SearchHistoryKind { query, landmark, pin }

class SearchHistoryEntry {
  const SearchHistoryEntry({
    required this.kind,
    required this.label,
    required this.timestampMs,
    this.subtitle = '',
    this.query = '',
    this.placeType = '',
    this.lat,
    this.lng,
    this.zoom,
  });

  final SearchHistoryKind kind;
  final String label;
  final String subtitle;
  final String query;
  final String placeType;
  final double? lat;
  final double? lng;
  final double? zoom;
  final int timestampMs;

  String get dedupKey => '${kind.name}:${label.trim().toLowerCase()}';

  Map<String, dynamic> toJson() => {
        'kind': kind.name,
        'label': label,
        'subtitle': subtitle,
        'query': query,
        'placeType': placeType,
        'lat': lat,
        'lng': lng,
        'zoom': zoom,
        'timestampMs': timestampMs,
      };

  static SearchHistoryEntry? fromJson(Map<String, dynamic> json) {
    final label = (json['label'] ?? '').toString().trim();
    if (label.isEmpty) return null;
    final kindStr = (json['kind'] ?? 'query').toString();
    final kind = SearchHistoryKind.values.firstWhere(
      (k) => k.name == kindStr,
      orElse: () => SearchHistoryKind.query,
    );
    return SearchHistoryEntry(
      kind: kind,
      label: label,
      subtitle: (json['subtitle'] ?? '').toString(),
      query: (json['query'] ?? '').toString(),
      placeType: (json['placeType'] ?? '').toString(),
      lat: (json['lat'] as num?)?.toDouble(),
      lng: (json['lng'] as num?)?.toDouble(),
      zoom: (json['zoom'] as num?)?.toDouble(),
      timestampMs: (json['timestampMs'] as num?)?.toInt() ?? 0,
    );
  }
}

/// Lightweight offline search history persisted inside SQLite `SyncMeta`
/// (zero schema migration, bounded to [maxEntries] items for low-RAM devices).
class SearchHistoryService {
  SearchHistoryService(this._db, {this.maxEntries = 100});

  static const String metaKey = 'search_history_v1';

  final AppDatabase _db;
  final int maxEntries;

  Future<List<SearchHistoryEntry>> load() async {
    final raw = await _db.getSyncMeta(metaKey);
    if (raw == null || raw.trim().isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      final items = <SearchHistoryEntry>[];
      for (final item in decoded) {
        if (item is Map<String, dynamic>) {
          final parsed = SearchHistoryEntry.fromJson(item);
          if (parsed != null) items.add(parsed);
        } else if (item is Map) {
          final parsed = SearchHistoryEntry.fromJson(
            item.map((k, v) => MapEntry(k.toString(), v)),
          );
          if (parsed != null) items.add(parsed);
        }
      }
      return items;
    } catch (_) {
      return const [];
    }
  }

  Future<List<SearchHistoryEntry>> addQuery(String query) async {
    final q = query.trim();
    if (q.isEmpty) return load();
    return _prepend(
      SearchHistoryEntry(
        kind: SearchHistoryKind.query,
        label: q,
        query: q,
        subtitle: 'คำค้นหาล่าสุด',
        timestampMs: DateTime.now().millisecondsSinceEpoch,
      ),
    );
  }

  Future<List<SearchHistoryEntry>> addLandmark(PlaceLandmark lm) async {
    final zoom = (lm.placeType == 'town' || lm.placeType == 'city') ? 13.5 : 15.5;
    return _prepend(
      SearchHistoryEntry(
        kind: SearchHistoryKind.landmark,
        label: lm.name,
        subtitle: lm.nameEn.isNotEmpty ? lm.nameEn : lm.placeType,
        placeType: lm.placeType,
        lat: lm.lat,
        lng: lm.lng,
        zoom: zoom,
        timestampMs: DateTime.now().millisecondsSinceEpoch,
      ),
    );
  }

  Future<List<SearchHistoryEntry>> addPin(HousePin pin) async {
    final label = 'บ้านเลขที่ ${pin.houseNo}${pin.moo.isNotEmpty ? ' ม.${pin.moo}' : ''}';
    final subtitle = [
      if (pin.subdistrict.isNotEmpty) 'ต.${pin.subdistrict}',
      if (pin.district.isNotEmpty) 'อ.${pin.district}',
    ].join(' ');
    return _prepend(
      SearchHistoryEntry(
        kind: SearchHistoryKind.pin,
        label: label,
        subtitle: subtitle,
        lat: pin.lat,
        lng: pin.lng,
        zoom: 16.5,
        timestampMs: DateTime.now().millisecondsSinceEpoch,
      ),
    );
  }

  Future<List<SearchHistoryEntry>> bumpEntry(SearchHistoryEntry entry) async {
    return _prepend(
      SearchHistoryEntry(
        kind: entry.kind,
        label: entry.label,
        subtitle: entry.subtitle,
        query: entry.query,
        placeType: entry.placeType,
        lat: entry.lat,
        lng: entry.lng,
        zoom: entry.zoom,
        timestampMs: DateTime.now().millisecondsSinceEpoch,
      ),
    );
  }

  Future<List<SearchHistoryEntry>> removeAt(int index) async {
    final current = List<SearchHistoryEntry>.from(await load());
    if (index < 0 || index >= current.length) return current;
    current.removeAt(index);
    await _save(current);
    return current;
  }

  Future<void> clear() async {
    await _db.setSyncMeta(metaKey, '[]');
  }

  Future<List<SearchHistoryEntry>> _prepend(SearchHistoryEntry entry) async {
    final current = await load();
    final updated = <SearchHistoryEntry>[
      entry,
      ...current.where((e) => e.dedupKey != entry.dedupKey),
    ];
    final capped = updated.length > maxEntries ? updated.sublist(0, maxEntries) : updated;
    await _save(capped);
    return capped;
  }

  Future<void> _save(List<SearchHistoryEntry> entries) async {
    final encoded = jsonEncode(entries.map((e) => e.toJson()).toList(growable: false));
    await _db.setSyncMeta(metaKey, encoded);
  }
}
