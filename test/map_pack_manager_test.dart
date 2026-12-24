import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:osm_pinmap_offline/core/db/app_database.dart';
import 'package:osm_pinmap_offline/core/map/map_pack_manager.dart';

class _FakeDownloadAdapter implements HttpClientAdapter {
  _FakeDownloadAdapter(this.bytes);
  final Uint8List bytes;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    return ResponseBody(
      Stream<Uint8List>.value(bytes),
      200,
      headers: {
        Headers.contentLengthHeader: [bytes.length.toString()],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  late AppDatabase db;
  late Directory tempDir;
  late MapPackManager manager;
  late String catalogJson;
  late String styleTemplateJson;

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    tempDir = await Directory.systemTemp.createTemp('pinmap_pack_test_');
    manager = MapPackManager(db, baseDirOverride: tempDir);
    catalogJson = await File('assets/map_packs/pack_catalog.json').readAsString();
    styleTemplateJson = await File('assets/map_styles/osm_outdoor_style.json').readAsString();
  });

  tearDown(() async {
    await db.close();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('catalog defines core Khon Kaen 8-district pack, Khon Kaen province, and 6 Thai regions', () async {
    final packs = await manager.loadCatalog(rawJsonOverride: catalogJson);
    expect(packs.length, 8);
    expect(packs.where((p) => p.tier == MapPackTier.core).map((p) => p.id), ['kk_8districts']);
    expect(packs.where((p) => p.tier == MapPackTier.addonProvince).map((p) => p.id), ['kk_province']);
    expect(packs.where((p) => p.tier == MapPackTier.addonRegion).length, 6);
  });

  test('importPackFile activates pack and prepareActiveStyle writes mbtiles:// source URL', () async {
    // Load catalog cache via override
    final packs = await manager.loadCatalog(rawJsonOverride: catalogJson);
    expect(packs.first.id, 'kk_8districts');

    // Before importing, fallback style has empty sources
    final before = await manager.prepareActiveStyle(
      rawCatalogOverride: catalogJson,
      rawStyleTemplateOverride: styleTemplateJson,
    );
    expect(before.hasOfflineTiles, isFalse);

    // Simulate installing kk_province.mbtiles directly in packs dir and activating
    final packsDir = await manager.getPacksDirectory();
    final fakeMbtiles = File(p.join(packsDir.path, 'kk_province.mbtiles'));
    await fakeMbtiles.writeAsBytes([1, 2, 3, 4]);
    await manager.activatePack('kk_province');

    final after = await manager.prepareActiveStyle(
      rawCatalogOverride: catalogJson,
      rawStyleTemplateOverride: styleTemplateJson,
    );
    expect(after.hasOfflineTiles, isTrue);
    expect(after.pack.id, 'kk_province');

    final writtenStyle = jsonDecode(await File(after.stylePath).readAsString()) as Map<String, dynamic>;
    final osmLocal = (writtenStyle['sources'] as Map)['osm_local'] as Map;
    expect(osmLocal['url'], 'mbtiles://${fakeMbtiles.path}');

    // Offline Night/Dark mode re-skins background to #141923 using the same mbtiles
    final dark = await manager.prepareActiveStyle(
      darkMode: true,
      rawCatalogOverride: catalogJson,
      rawStyleTemplateOverride: styleTemplateJson,
    );
    final darkJson = jsonDecode(await File(dark.stylePath).readAsString()) as Map<String, dynamic>;
    final bgLayer = (darkJson['layers'] as List)
        .cast<Map<String, dynamic>>()
        .firstWhere((l) => l['type'] == 'background');
    expect((bgLayer['paint'] as Map)['background-color'], '#141923');
  });

  test('satellite style uses Esri z17 overzoom online with offline fallback, and MBTiles when offline', () async {
    final packsDir = await manager.getPacksDirectory();
    await File(p.join(packsDir.path, 'kk_8districts.mbtiles')).writeAsBytes([1, 2, 3, 4]);
    await File(p.join(packsDir.path, MapPackManager.kk8SatellitePackFileName))
        .writeAsBytes(List<int>.filled(12000, 7));
    await manager.activatePack('kk_8districts');

    final online = await manager.prepareActiveStyle(
      satelliteMode: true,
      satelliteOnline: true,
      rawCatalogOverride: catalogJson,
      rawStyleTemplateOverride: styleTemplateJson,
    );
    final onlineJson = jsonDecode(await File(online.stylePath).readAsString()) as Map<String, dynamic>;
    final onlineSources = onlineJson['sources'] as Map<String, dynamic>;
    final esri = onlineSources['esri_satellite'] as Map<String, dynamic>;
    expect(esri['maxzoom'], MapPackManager.esriSatelliteMaxZoom);
    expect(esri['maxzoom'], 17);
    expect(esri['tiles'], [MapPackManager.esriSatelliteTileUrl]);
    expect((onlineSources['satellite_offline_fallback'] as Map)['url'], startsWith('mbtiles://'));
    final onlineLayerIds = (onlineJson['layers'] as List)
        .cast<Map<String, dynamic>>()
        .map((l) => l['id'])
        .toList();
    expect(onlineLayerIds.indexOf('satellite-imagery-offline-fallback'),
        lessThan(onlineLayerIds.indexOf('satellite-imagery')));

    final offline = await manager.prepareActiveStyle(
      satelliteMode: true,
      satelliteOnline: false,
      rawCatalogOverride: catalogJson,
      rawStyleTemplateOverride: styleTemplateJson,
    );
    final offlineJson = jsonDecode(await File(offline.stylePath).readAsString()) as Map<String, dynamic>;
    final offlineSources = offlineJson['sources'] as Map<String, dynamic>;
    final esriOffline = offlineSources['esri_satellite'] as Map<String, dynamic>;
    expect(esriOffline['url'], startsWith('mbtiles://'));
    expect(esriOffline.containsKey('tiles'), isFalse);
    expect(offlineSources.containsKey('satellite_offline_fallback'), isFalse);
  });

  test('downloadPack streams to disk, verifies SHA-256, and cleans up on mismatch', () async {
    final payload = Uint8List.fromList(utf8.encode('fake-mbtiles-binary-content'));
    final validHash = sha256.convert(payload).toString();
    final dio = Dio()..httpClientAdapter = _FakeDownloadAdapter(payload);
    final dlManager = MapPackManager(db, baseDirOverride: tempDir, dio: dio);

    // 1. Valid SHA-256 succeeds and activates pack
    final file = await dlManager.downloadPack(
      'kk_province',
      baseUrl: 'https://example.com/maps',
      expectedSha256: validHash,
      rawCatalogOverride: catalogJson,
    );
    expect(await file.exists(), isTrue);
    expect(await file.readAsBytes(), payload);
    expect(await dlManager.getActivePackId(), 'kk_province');

    // 2. Corrupted SHA-256 throws FormatException and removes .part file
    await expectLater(
      () => dlManager.downloadPack(
        'th_east',
        baseUrl: 'https://example.com/maps',
        expectedSha256: '0000000000000000000000000000000000000000000000000000000000000000',
        rawCatalogOverride: catalogJson,
      ),
      throwsA(isA<FormatException>()),
    );
    final packsDir = await dlManager.getPacksDirectory();
    expect(await File(p.join(packsDir.path, 'th_east.mbtiles')).exists(), isFalse);
    expect(await File(p.join(packsDir.path, 'th_east.mbtiles.part')).exists(), isFalse);
  });
}
