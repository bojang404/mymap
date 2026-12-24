import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter/services.dart';

import '../db/app_database.dart';

/// Seeds bundled HDX Khon Kaen Populated Places (villages/towns) and Points of
/// Interest (government offices, temples, schools, fuel stations, hospitals,
/// markets) into the read-only [PlaceLandmarks] SQLite table.
class PlaceLandmarkSeeder {
  const PlaceLandmarkSeeder(this._db);

  static const String placesAssetPath = 'assets/map_packs/khonkaen_places.json';
  static const String poisAssetPath = 'assets/map_packs/khonkaen_pois.json';
  static const String justiceAssetPath = 'assets/map_packs/th_justice_agencies.json';
  static const String _metaSeedVersion = 'landmarks_seed_version';
  static const String metaCoreOtaUpdatedAt = 'landmarks_ota_updated_at';
  static const String currentSeedVersion = 'v19_longdo_key_pois_calibrated';
  static const String coreOtaBaseUrl =
      'https://raw.githubusercontent.com/bojang404/mymap/main/assets/map_packs';

  final AppDatabase _db;

  /// Downloads the 3 latest core landmark JSON files directly from GitHub (`main`)
  /// and atomically updates `place_landmarks` without requiring an APK rebuild.
  Future<int> updateCoreFromGitHub({Dio? dio}) async {
    final client = dio ??
        Dio(
          BaseOptions(
            connectTimeout: const Duration(seconds: 15),
            receiveTimeout: const Duration(seconds: 45),
          ),
        );
    final opts = Options(responseType: ResponseType.plain);
    final placesResp = await client.get<String>('$coreOtaBaseUrl/khonkaen_places.json', options: opts);
    final poisResp = await client.get<String>('$coreOtaBaseUrl/khonkaen_pois.json', options: opts);
    final justiceResp =
        await client.get<String>('$coreOtaBaseUrl/th_justice_agencies.json', options: opts);

    final placesEntries = _parseEntries(placesResp.data ?? '');
    final poisEntries = _parseEntries(poisResp.data ?? '');
    final justiceEntries = _parseEntries(justiceResp.data ?? '');
    if (placesEntries.isEmpty || poisEntries.isEmpty) {
      throw const FormatException('ข้อมูลพิกัดหลักจาก GitHub ไม่สมบูรณ์');
    }

    await _db.customStatement("DELETE FROM place_landmarks WHERE place_type = 'moo_village'");
    await _db.seedLandmarksBatch([...placesEntries, ...poisEntries, ...justiceEntries]);
    await _db.setSyncMeta(_metaSeedVersion, currentSeedVersion);
    await _db.setSyncMeta(metaCoreOtaUpdatedAt, DateTime.now().toUtc().toIso8601String());
    return placesEntries.length + poisEntries.length + justiceEntries.length;
  }

  Future<int> seedIfEmpty({
    String? rawPlacesJsonOverride,
    String? rawPoisJsonOverride,
    String? rawJusticeJsonOverride,
  }) async {
    final seededVersion = await _db.getSyncMeta(_metaSeedVersion);
    final existing = await _db.countLandmarks();
    if (seededVersion == currentSeedVersion && existing > 0) {
      return existing;
    }

    final placesRaw = rawPlacesJsonOverride ?? await rootBundle.loadString(placesAssetPath);
    final poisRaw = rawPoisJsonOverride ?? await rootBundle.loadString(poisAssetPath);
    final justiceRaw = rawJusticeJsonOverride ?? await rootBundle.loadString(justiceAssetPath);

    final entries = <PlaceLandmarksCompanion>[
      ..._parseEntries(placesRaw),
      ..._parseEntries(poisRaw),
      ..._parseEntries(justiceRaw),
    ];

    await _db.customStatement("DELETE FROM place_landmarks WHERE place_type = 'moo_village'");
    await _db.seedLandmarksBatch(entries);
    await _db.setSyncMeta(_metaSeedVersion, currentSeedVersion);
    return _db.countLandmarks();
  }

  List<PlaceLandmarksCompanion> _parseEntries(String rawJson) {
    final list = jsonDecode(rawJson) as List<dynamic>;
    final entries = <PlaceLandmarksCompanion>[];
    for (final item in list) {
      if (item is! Map) continue;
      final id = item['id']?.toString() ?? '';
      final name = item['name']?.toString() ?? '';
      final lat = (item['lat'] as num?)?.toDouble();
      final lng = (item['lng'] as num?)?.toDouble();
      if (id.isEmpty || name.isEmpty || lat == null || lng == null) continue;

      entries.add(
        PlaceLandmarksCompanion(
          id: Value(id),
          name: Value(name),
          nameEn: Value(item['name_en']?.toString() ?? ''),
          placeType: Value(item['place_type']?.toString() ?? 'village'),
          soi: Value(item['soi']?.toString().trim() ?? ''),
          road: Value(item['road']?.toString().trim() ?? ''),
          lat: Value(lat),
          lng: Value(lng),
        ),
      );
    }
    return entries;
  }
}
