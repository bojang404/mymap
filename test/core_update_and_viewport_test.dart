import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:osm_pinmap_offline/core/db/app_database.dart';
import 'package:osm_pinmap_offline/core/map/place_landmark_seeder.dart';

class _StubAdapter implements HttpClientAdapter {
  _StubAdapter(this.responses);
  final Map<String, String> responses;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final uri = options.uri.toString();
    for (final entry in responses.entries) {
      if (uri.endsWith(entry.key)) {
        return ResponseBody.fromString(
          entry.value,
          200,
          headers: {
            Headers.contentTypeHeader: ['application/json; charset=utf-8'],
          },
        );
      }
    }
    return ResponseBody.fromString('Not found', 404);
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  late AppDatabase db;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
  });

  tearDown(() async {
    await db.close();
  });

  test('reseedLandmarks clears stale core rows while preserving addon & override rows', () async {
    await db.seedLandmarksBatch([
      PlaceLandmarksCompanion.insert(
        id: 'old_core_ghost',
        name: 'จุดเก่าที่ถูกลบแล้ว',
        placeType: const Value('government'),
        lat: 15.81,
        lng: 102.60,
      ),
      PlaceLandmarksCompanion.insert(
        id: 'thv_keep_1',
        name: 'หมู่บ้านทั่วไทย',
        placeType: const Value('village'),
        lat: 18.79,
        lng: 98.98,
      ),
      PlaceLandmarksCompanion.insert(
        id: 'reg_ne_keep_1',
        name: 'วัดภาคอีสาน',
        placeType: const Value('temple'),
        lat: 16.44,
        lng: 102.83,
      ),
      PlaceLandmarksCompanion.insert(
        id: 'cpm_ov_keep_1',
        name: 'หมู่บ้านจาก Court Pin Map',
        placeType: const Value('moo_village'),
        lat: 15.82,
        lng: 102.61,
      ),
    ]);

    await db.reseedLandmarks([
      PlaceLandmarksCompanion.insert(
        id: 'new_core_1',
        name: 'ศาลจังหวัดพล',
        placeType: const Value('justice'),
        lat: 15.80757,
        lng: 102.60117,
      ),
    ]);

    expect(await db.getLandmarkById('old_core_ghost'), isNull);
    expect(await db.getLandmarkById('new_core_1'), isNotNull);
    expect(await db.getLandmarkById('thv_keep_1'), isNotNull);
    expect(await db.getLandmarkById('reg_ne_keep_1'), isNotNull);
    expect(await db.getLandmarkById('cpm_ov_keep_1'), isNotNull);
  });

  test('PlaceLandmarkSeeder.checkCoreUpdate & updateCoreFromGitHub track remote version', () async {
    await db.setSyncMeta('landmarks_seed_version', 'v21_old');

    final dio = Dio();
    dio.httpClientAdapter = _StubAdapter({
      'core_landmarks_version.json': jsonEncode({
        'version': 'v23_future_test',
        'updated_at': '2026-12-29',
        'summary': 'อัปเดตทดสอบ',
      }),
      'khonkaen_places.json': jsonEncode([
        {'id': 'kk8_moo_1', 'name': 'บ้านทดสอบ ม.1', 'place_type': 'moo_village', 'lat': 15.81, 'lng': 102.60},
      ]),
      'khonkaen_pois.json': jsonEncode([
        {'id': 'poi_1', 'name': 'ศาลจังหวัดพล', 'place_type': 'justice', 'lat': 15.80757, 'lng': 102.60117},
      ]),
      'th_justice_agencies.json': jsonEncode([]),
    });

    final seeder = PlaceLandmarkSeeder(db);
    final before = await seeder.checkCoreUpdate(dio: dio);
    expect(before, isNotNull);
    expect(before!.hasUpdate, isTrue);
    expect(before.remoteVersion, 'v23_future_test');
    expect(before.installedVersion, 'v21_old');

    final count = await seeder.updateCoreFromGitHub(dio: dio);
    expect(count, 2);

    final after = await seeder.checkCoreUpdate(dio: dio);
    expect(after, isNotNull);
    expect(after!.hasUpdate, isFalse);
    expect(after.installedVersion, 'v23_future_test');
  });
}
