import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:osm_pinmap_offline/core/db/app_database.dart';
import 'package:osm_pinmap_offline/core/map/place_landmark_seeder.dart';
import 'package:osm_pinmap_offline/features/pins/pin_editor_sheet.dart';

void main() {
  late AppDatabase db;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
  });

  tearDown(() async {
    await db.close();
  });

  test('seeds bundled HDX Khon Kaen places + POIs and searches by Thai name and category', () async {
    final placesJson = await File('assets/map_packs/khonkaen_places.json').readAsString();
    final poisJson = await File('assets/map_packs/khonkaen_pois.json').readAsString();
    final justiceJson = await File('assets/map_packs/th_justice_agencies.json').readAsString();
    final seeder = PlaceLandmarkSeeder(db);

    final seededCount = await seeder.seedIfEmpty(
      rawPlacesJsonOverride: placesJson,
      rawPoisJsonOverride: poisJson,
      rawJusticeJsonOverride: justiceJson,
    );
    expect(seededCount, greaterThan(5000));

    // Idempotent second call
    final secondCount = await seeder.seedIfEmpty(
      rawPlacesJsonOverride: placesJson,
      rawPoisJsonOverride: poisJson,
      rawJusticeJsonOverride: justiceJson,
    );
    expect(secondCount, seededCount);

    // Search Thai village/district name including structured moo number from khonkaen.json
    final villageHits = await db.searchLandmarks('บ้านไผ่', category: 'village');
    expect(villageHits, isNotEmpty);

    final mooHits = await db.searchLandmarks('หนองผือ', category: 'village');
    expect(mooHits.any((h) => h.name.contains('ม.1') && h.name.contains('ต.บ้านไผ่')), isTrue);

    // Browse POI categories directly (empty query + category filter) sorted nearest -> farthest
    const refLat = 15.8167; // Amphoe Phon center
    const refLng = 102.5989;
    for (final cat in ['justice', 'government', 'temple', 'school', 'fuel', 'hospital', 'market', 'restaurant', 'cafe', 'lodging', 'auto', 'tourism']) {
      final hits = await db.searchLandmarks(
        '',
        category: cat,
        nearLat: refLat,
        nearLng: refLng,
        limit: 5,
      );
      expect(hits, isNotEmpty, reason: 'Expected POIs in category $cat');
      expect(hits.every((h) => h.placeType == cat), isTrue);
      // Verify monotonic non-decreasing approximate distance from (refLat, refLng)
      double prevDistSq = -1;
      for (final h in hits) {
        final dLat = h.lat - refLat;
        final dLng = h.lng - refLng;
        final distSq = dLat * dLat + dLng * dLng * 0.923;
        expect(distSq, greaterThanOrEqualTo(prevDistSq - 1e-9),
            reason: 'Expected $cat results sorted nearest to farthest');
        prevDistSq = distSq;
      }
    }

    // Offline reverse-geocoding guesses moo, subdistrict, district from coordinates
    final guessed = await db.findNearestVillageAddress(16.1003, 102.7160);
    expect(guessed, isNotNull);
    expect(guessed!.moo, '1');
    expect(guessed.subdistrict, 'บ้านไผ่');
    expect(guessed.district, 'บ้านไผ่');
    expect(guessed.distanceMeters, lessThan(200));

    // Separate Soi and Road helpers round-trip cleanly
    final combined = combineRoadAndSoi('5', 'มิตรภาพ');
    expect(combined, 'ซอย 5 ถนน มิตรภาพ');
    final split = parseRoadAndSoi(combined);
    expect(split.soi, '5');
    expect(split.road, 'มิตรภาพ');

    // Full multi-word soi, highways, and full-name round trips
    expect(
      combineRoadAndSoi('ซอย ประชาคมร่วมใจ 1', 'ถนนมิตรภาพ'),
      'ซอย ประชาคมร่วมใจ 1 ถนน มิตรภาพ',
    );
    final fullSplit = parseRoadAndSoi('ซอย ประชาคมร่วมใจ 1 ถนน มิตรภาพ');
    expect(fullSplit.soi, 'ประชาคมร่วมใจ 1');
    expect(fullSplit.road, 'มิตรภาพ');
    expect(parseRoadAndSoi('ถนนมิตรภาพ').road, 'มิตรภาพ');
    expect(
      combineRoadAndSoi('', 'ทางหลวงแผ่นดินหมายเลข 2440'),
      'ทางหลวงแผ่นดินหมายเลข 2440',
    );
    expect(
      parseRoadAndSoi('ทางหลวงแผ่นดินหมายเลข 2440').road,
      'ทางหลวงแผ่นดินหมายเลข 2440',
    );

    // Ensure landmarks never pollute house_pins sync table
    expect(await db.getPendingSyncPins(), isEmpty);
  });

  test('seeds soi/road fields and searches / reverse-guesses by soi and road', () async {
    final raw = jsonEncode([
      {
        'id': 'v_soi',
        'name': 'บ้านทดสอบ ม.1 ต.ในเมือง อ.เมืองขอนแก่น',
        'name_en': '',
        'place_type': 'moo_village',
        'soi': 'ซอย ประชาคมร่วมใจ 1',
        'road': 'ถนนศรีจันทร์',
        'lat': 16.432000,
        'lng': 102.828000,
      },
    ]);
    final seeder = PlaceLandmarkSeeder(db);
    await seeder.seedIfEmpty(
      rawPlacesJsonOverride: raw,
      rawPoisJsonOverride: '[]',
      rawJusticeJsonOverride: '[]',
    );

    final bySoi = await db.searchLandmarks('ประชาคมร่วมใจ');
    expect(bySoi.single.soi, 'ซอย ประชาคมร่วมใจ 1');
    expect(bySoi.single.road, 'ถนนศรีจันทร์');

    final byRoad = await db.searchLandmarks('ศรีจันทร์', category: 'village');
    expect(byRoad.single.id, 'v_soi');

    final guessed = await db.findNearestVillageAddress(16.432000, 102.828000);
    expect(guessed, isNotNull);
    expect(guessed!.soi, 'ซอย ประชาคมร่วมใจ 1');
    expect(guessed.road, 'ถนนศรีจันทร์');
  });
}
