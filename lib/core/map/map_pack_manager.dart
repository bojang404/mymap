import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter/foundation.dart' show compute;
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../config/low_ram_config.dart';
import '../db/app_database.dart';
import 'place_landmark_seeder.dart';

enum MapPackTier { core, addonProvince, addonRegion }

class PoiPackSpec {
  const PoiPackSpec({
    required this.id,
    required this.fileName,
    required this.idPrefix,
    required this.titleTh,
    required this.descriptionTh,
    required this.pointCountLabel,
  });

  final String id;
  final String fileName;
  final String idPrefix;
  final String titleTh;
  final String descriptionTh;
  final String pointCountLabel;
}

class RoadGraphPackSpec {
  const RoadGraphPackSpec({
    required this.id,
    required this.fileName,
    required this.titleTh,
    required this.descriptionTh,
    required this.installedSuffix,
  });

  final String id;
  final String fileName;
  final String titleTh;
  final String descriptionTh;
  final String installedSuffix;
}

class ProvinceRoadPackSpec {
  const ProvinceRoadPackSpec({
    required this.pcode,
    required this.region,
    required this.nameTh,
    required this.nameEn,
    required this.fileName,
    required this.sizeBytes,
    required this.bounds,
  });

  final String pcode;
  final String region;
  final String nameTh;
  final String nameEn;
  final String fileName;
  final int sizeBytes;
  final List<double> bounds; // [south, west, north, east]

  double get sizeMb => sizeBytes / (1024 * 1024);

  factory ProvinceRoadPackSpec.fromJson(Map<String, dynamic> json) {
    return ProvinceRoadPackSpec(
      pcode: json['pcode'].toString(),
      region: json['region'].toString(),
      nameTh: json['name_th'].toString(),
      nameEn: json['name_en'].toString(),
      fileName: json['file_name'].toString(),
      sizeBytes: (json['size_bytes'] as num?)?.toInt() ?? 0,
      bounds: (json['bounds'] as List).map((e) => (e as num).toDouble()).toList(growable: false),
    );
  }
}

class BoundaryPackSpec {
  const BoundaryPackSpec({
    required this.id,
    required this.gzFileName,
    required this.plainFileName,
    required this.titleTh,
    required this.descriptionTh,
  });

  final String id;
  final String gzFileName;
  final String plainFileName;
  final String titleTh;
  final String descriptionTh;
}

class MapPackSpec {
  const MapPackSpec({
    required this.id,
    required this.tier,
    required this.nameTh,
    required this.descriptionTh,
    required this.fileName,
    required this.bounds,
    required this.centerLat,
    required this.centerLng,
    required this.defaultZoom,
    required this.maxZoom,
  });

  final String id;
  final MapPackTier tier;
  final String nameTh;
  final String descriptionTh;
  final String fileName;
  final List<double> bounds; // [minLon, minLat, maxLon, maxLat]
  final double centerLat;
  final double centerLng;
  final double defaultZoom;
  final int maxZoom;

  factory MapPackSpec.fromJson(Map<String, dynamic> json) {
    final tierRaw = json['tier']?.toString() ?? 'addon_region';
    final tier = switch (tierRaw) {
      'core' => MapPackTier.core,
      'addon_province' => MapPackTier.addonProvince,
      _ => MapPackTier.addonRegion,
    };
    final center = (json['center'] as List).map((e) => (e as num).toDouble()).toList();
    final bounds = (json['bounds'] as List).map((e) => (e as num).toDouble()).toList();
    return MapPackSpec(
      id: json['id'].toString(),
      tier: tier,
      nameTh: json['name_th'].toString(),
      descriptionTh: json['description_th'].toString(),
      fileName: json['file_name'].toString(),
      bounds: bounds,
      centerLat: center[0],
      centerLng: center[1],
      defaultZoom: (json['default_zoom'] as num).toDouble(),
      maxZoom: (json['max_zoom'] as num).toInt(),
    );
  }
}

class MapPackStatus {
  const MapPackStatus({
    required this.spec,
    required this.installed,
    required this.active,
    required this.filePath,
    required this.sizeBytes,
  });

  final MapPackSpec spec;
  final bool installed;
  final bool active;
  final String filePath;
  final int sizeBytes;

  double get sizeMb => sizeBytes / (1024 * 1024);
}

class RemotePackMeta {
  const RemotePackMeta({
    required this.id,
    required this.fileName,
    required this.sizeBytes,
    required this.sha256,
  });

  final String id;
  final String fileName;
  final int sizeBytes;
  final String sha256;

  double get sizeMb => sizeBytes / (1024 * 1024);
}

class ActiveMapStyle {
  const ActiveMapStyle({
    required this.stylePath,
    required this.pack,
    required this.hasOfflineTiles,
  });

  final String stylePath;
  final MapPackSpec pack;
  final bool hasOfflineTiles;
}

/// Manages the core Khon Kaen 8-district pack plus optional add-on packs
/// (full Khon Kaen province and Thailand's 6 regions) under app storage.
class MapPackManager {
  MapPackManager(this._db, {Directory? baseDirOverride, Dio? dio})
      : _baseDirOverride = baseDirOverride,
        _dio = dio ??
            Dio(
              BaseOptions(
                connectTimeout: const Duration(seconds: 20),
                receiveTimeout: const Duration(minutes: 10),
                followRedirects: true,
                maxRedirects: 5,
              ),
            );

  static const String catalogAssetPath = 'assets/map_packs/pack_catalog.json';
  static const String provinceRoadsCatalogAssetPath = 'assets/map_packs/province_roads_catalog.json';
  static const String bundledCoreAssetPath = 'assets/map_packs/kk_8districts.mbtiles';
  static const String bundledFontStack = 'Noto Sans Regular';
  static const List<String> bundledFontRanges = ['0-255.pbf', '3584-3839.pbf'];
  static const String styleTemplateAssetPath = 'assets/map_styles/osm_outdoor_style.json';
  static const String defaultPackId = 'kk_8districts';
  static const String _metaActivePack = 'active_map_pack_id';
  static const String metaPacksBaseUrl = 'map_packs_base_url';
  static const String metaHighRamMode = 'high_ram_mode';
  static const String provinceRoadGraphFileName = 'kk_province_roads.json.gz';
  static const String isanRoadGraphFileName = 'th_northeast_roads.json.gz';
  static const String isanPoisPackFileName = 'th_northeast_pois.json.gz';

  static const List<RoadGraphPackSpec> roadGraphPackCatalog = [
    RoadGraphPackSpec(
      id: 'roads_kk_province',
      fileName: 'kk_province_roads.json.gz',
      titleTh: 'กราฟถนนทั้ง จ.ขอนแก่น (26 อำเภอ)',
      descriptionTh: 'นำทางออฟไลน์ครบทุกถนน/ซอยทั้งจังหวัดขอนแก่น (~5.8 MB)',
      installedSuffix: 'พร้อมนำทางออฟไลน์ทั้ง 26 อำเภอ จ.ขอนแก่นแล้ว',
    ),
    RoadGraphPackSpec(
      id: 'roads_th_all_highways',
      fileName: 'th_all_highways_roads.json.gz',
      titleTh: 'กราฟถนนทั้งประเทศไทย (77 จังหวัด · ข้ามภาคได้)',
      descriptionTh: 'นำทางออฟไลน์ข้ามภาคเหนือ–อีสาน–กลาง–ใต้ต่อเนื่องทั้งประเทศ (~15.2 MB)',
      installedSuffix: 'พร้อมนำทางออฟไลน์ข้ามภาคทั่วประเทศไทยแล้ว',
    ),
    RoadGraphPackSpec(
      id: 'roads_th_northeast',
      fileName: 'th_northeast_roads.json.gz',
      titleTh: 'กราฟถนนภาคอีสาน (20 จังหวัด)',
      descriptionTh: 'นำทางออฟไลน์ทางหลวงหลัก–รองครบ 20 จังหวัดภาคอีสาน (~4.3 MB)',
      installedSuffix: 'พร้อมนำทางออฟไลน์ภาคอีสานแล้ว',
    ),
    RoadGraphPackSpec(
      id: 'roads_th_north',
      fileName: 'th_north_roads.json.gz',
      titleTh: 'กราฟถนนภาคเหนือ',
      descriptionTh: 'นำทางออฟไลน์ทางหลวงหลัก–รองครอบคลุมภาคเหนือ',
      installedSuffix: 'พร้อมนำทางออฟไลน์ภาคเหนือแล้ว',
    ),
    RoadGraphPackSpec(
      id: 'roads_th_central',
      fileName: 'th_central_roads.json.gz',
      titleTh: 'กราฟถนนภาคกลาง & กทม.',
      descriptionTh: 'นำทางออฟไลน์ทางหลวงหลัก–รองภาคกลางและปริมณฑล',
      installedSuffix: 'พร้อมนำทางออฟไลน์ภาคกลางแล้ว',
    ),
    RoadGraphPackSpec(
      id: 'roads_th_east',
      fileName: 'th_east_roads.json.gz',
      titleTh: 'กราฟถนนภาคตะวันออก',
      descriptionTh: 'นำทางออฟไลน์ทางหลวงหลัก–รองภาคตะวันออก',
      installedSuffix: 'พร้อมนำทางออฟไลน์ภาคตะวันออกแล้ว',
    ),
    RoadGraphPackSpec(
      id: 'roads_th_west',
      fileName: 'th_west_roads.json.gz',
      titleTh: 'กราฟถนนภาคตะวันตก',
      descriptionTh: 'นำทางออฟไลน์ทางหลวงหลัก–รองภาคตะวันตก',
      installedSuffix: 'พร้อมนำทางออฟไลน์ภาคตะวันตกแล้ว',
    ),
    RoadGraphPackSpec(
      id: 'roads_th_south',
      fileName: 'th_south_roads.json.gz',
      titleTh: 'กราฟถนนภาคใต้',
      descriptionTh: 'นำทางออฟไลน์ทางหลวงหลัก–รองครอบคลุมภาคใต้',
      installedSuffix: 'พร้อมนำทางออฟไลน์ภาคใต้แล้ว',
    ),
  ];

  static const List<BoundaryPackSpec> boundaryPackCatalog = [
    BoundaryPackSpec(
      id: 'bnd_kk_province',
      gzFileName: 'kk_admin_boundaries.geojson.gz',
      plainFileName: 'kk_admin_boundaries.geojson',
      titleTh: 'เส้นแบ่งเขต จ.ขอนแก่น (26 อำเภอ / 199 ตำบล)',
      descriptionTh: 'แสดงเส้นแบ่งเขตอำเภอและตำบล จ.ขอนแก่น (~0.2 MB)',
    ),
    BoundaryPackSpec(
      id: 'bnd_th_northeast',
      gzFileName: 'th_northeast_boundaries.geojson.gz',
      plainFileName: 'th_northeast_boundaries.geojson',
      titleTh: 'เส้นแบ่งเขตภาคอีสาน (20 จังหวัด)',
      descriptionTh: 'เส้นแบ่งเขตอำเภอและตำบลครบทุกจังหวัดภาคอีสาน',
    ),
    BoundaryPackSpec(
      id: 'bnd_th_north',
      gzFileName: 'th_north_boundaries.geojson.gz',
      plainFileName: 'th_north_boundaries.geojson',
      titleTh: 'เส้นแบ่งเขตภาคเหนือ',
      descriptionTh: 'เส้นแบ่งเขตอำเภอและตำบลครบทุกจังหวัดภาคเหนือ',
    ),
    BoundaryPackSpec(
      id: 'bnd_th_central',
      gzFileName: 'th_central_boundaries.geojson.gz',
      plainFileName: 'th_central_boundaries.geojson',
      titleTh: 'เส้นแบ่งเขตภาคกลาง & กทม.',
      descriptionTh: 'เส้นแบ่งเขตอำเภอ/เขต และตำบล/แขวง ภาคกลางและ กทม.',
    ),
    BoundaryPackSpec(
      id: 'bnd_th_east',
      gzFileName: 'th_east_boundaries.geojson.gz',
      plainFileName: 'th_east_boundaries.geojson',
      titleTh: 'เส้นแบ่งเขตภาคตะวันออก',
      descriptionTh: 'เส้นแบ่งเขตอำเภอและตำบลครบทุกจังหวัดภาคตะวันออก',
    ),
    BoundaryPackSpec(
      id: 'bnd_th_west',
      gzFileName: 'th_west_boundaries.geojson.gz',
      plainFileName: 'th_west_boundaries.geojson',
      titleTh: 'เส้นแบ่งเขตภาคตะวันตก',
      descriptionTh: 'เส้นแบ่งเขตอำเภอและตำบลครบทุกจังหวัดภาคตะวันตก',
    ),
    BoundaryPackSpec(
      id: 'bnd_th_south',
      gzFileName: 'th_south_boundaries.geojson.gz',
      plainFileName: 'th_south_boundaries.geojson',
      titleTh: 'เส้นแบ่งเขตภาคใต้',
      descriptionTh: 'เส้นแบ่งเขตอำเภอและตำบลครบทุกจังหวัดภาคใต้',
    ),
  ];
  static const List<PoiPackSpec> poiPackCatalog = [
    PoiPackSpec(
      id: 'poi_th_all_villages',
      fileName: 'th_all_villages.json.gz',
      idPrefix: 'thv_',
      titleTh: 'พิกัดหมู่บ้านและชุมชนทั่วไทย (32,835 แห่ง · 77 จังหวัด)',
      descriptionTh: 'หมู่บ้าน/ชุมชนพร้อมชื่อ ตำบล อำเภอ จังหวัด ครบทั้ง 77 จังหวัด (~1.4 MB) ค้นหาและปักหมุดได้ทั่วประเทศ',
      pointCountLabel: '32,835 หมู่บ้าน ทั่วไทย',
    ),
    PoiPackSpec(
      id: 'poi_th_all',
      fileName: 'th_all_pois.json.gz',
      idPrefix: 'reg_all_',
      titleTh: 'จุดพิกัดทั้งประเทศไทย (123,680 จุด)',
      descriptionTh: 'หมู่บ้าน วัด รร. ปั๊ม รพ. 7-11 ร้านอาหาร คาเฟ่ โรงแรม อู่ซ่อมรถ ท่องเที่ยว ครบ 77 จังหวัด (~2.8 MB)',
      pointCountLabel: '123,680 จุด ทั่วไทย',
    ),
    PoiPackSpec(
      id: 'poi_th_northeast',
      fileName: 'th_northeast_pois.json.gz',
      idPrefix: 'reg_ne_',
      titleTh: 'จุดพิกัดภาคอีสาน (27,905 จุด)',
      descriptionTh: 'หมู่บ้านและสถานที่สำคัญครบทุกหมวด 20 จังหวัดภาคอีสาน (~0.6 MB)',
      pointCountLabel: '27,905 จุด ภาคอีสาน',
    ),
    PoiPackSpec(
      id: 'poi_th_north',
      fileName: 'th_north_pois.json.gz',
      idPrefix: 'reg_n_',
      titleTh: 'จุดพิกัดภาคเหนือ (36,287 จุด)',
      descriptionTh: 'หมู่บ้านและสถานที่สำคัญครบทุกหมวดภาคเหนือ (~0.8 MB)',
      pointCountLabel: '36,287 จุด ภาคเหนือ',
    ),
    PoiPackSpec(
      id: 'poi_th_central',
      fileName: 'th_central_pois.json.gz',
      idPrefix: 'reg_c_',
      titleTh: 'จุดพิกัดภาคกลาง & กทม. (38,234 จุด)',
      descriptionTh: 'หมู่บ้านและสถานที่สำคัญครบทุกหมวดภาคกลางและปริมณฑล (~0.8 MB)',
      pointCountLabel: '38,234 จุด ภาคกลาง',
    ),
    PoiPackSpec(
      id: 'poi_th_east',
      fileName: 'th_east_pois.json.gz',
      idPrefix: 'reg_e_',
      titleTh: 'จุดพิกัดภาคตะวันออก (13,378 จุด)',
      descriptionTh: 'หมู่บ้านและสถานที่สำคัญครบทุกหมวดภาคตะวันออก (~0.3 MB)',
      pointCountLabel: '13,378 จุด ภาคตะวันออก',
    ),
    PoiPackSpec(
      id: 'poi_th_west',
      fileName: 'th_west_pois.json.gz',
      idPrefix: 'reg_w_',
      titleTh: 'จุดพิกัดภาคตะวันตก (17,921 จุด)',
      descriptionTh: 'หมู่บ้านและสถานที่สำคัญครบทุกหมวดภาคตะวันตก (~0.4 MB)',
      pointCountLabel: '17,921 จุด ภาคตะวันตก',
    ),
    PoiPackSpec(
      id: 'poi_th_south',
      fileName: 'th_south_pois.json.gz',
      idPrefix: 'reg_s_',
      titleTh: 'จุดพิกัดภาคใต้ (19,483 จุด)',
      descriptionTh: 'หมู่บ้านและสถานที่สำคัญครบทุกหมวดภาคใต้ (~0.4 MB)',
      pointCountLabel: '19,483 จุด ภาคใต้',
    ),
  ];
  static const String kkBoundariesPackFileName = 'kk_admin_boundaries.geojson.gz';
  static const String kkBoundariesPlainFileName = 'kk_admin_boundaries.geojson';
  static const String kk8SatellitePackFileName = 'kk_8districts_satellite.mbtiles';
  static const String kk8SatelliteHdPackFileName = 'kk_8districts_satellite_hd.mbtiles';
  static const String defaultBaseUrl = String.fromEnvironment('MAP_PACKS_BASE_URL', defaultValue: '');

  final AppDatabase _db;
  final Directory? _baseDirOverride;
  final Dio _dio;
  List<MapPackSpec>? _catalogCache;
  List<ProvinceRoadPackSpec>? _provinceRoadCatalogCache;

  Future<int> updateCoreLandmarksOnline() {
    return PlaceLandmarkSeeder(_db).updateCoreFromGitHub(dio: _dio);
  }

  Future<CoreLandmarksVersionInfo?> checkCoreLandmarksUpdate() {
    return PlaceLandmarkSeeder(_db).checkCoreUpdate(dio: _dio);
  }

  Future<String?> getCoreLandmarksOtaUpdatedAt() {
    return _db.getSyncMeta(PlaceLandmarkSeeder.metaCoreOtaUpdatedAt);
  }

  Future<Directory> getPacksDirectory() async {
    final base = _baseDirOverride ?? await getApplicationDocumentsDirectory();
    final dir = Directory(p.join(base.path, 'map_packs'));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  /// Extracts the bundled core pack (`kk_8districts.mbtiles`) and offline
  /// Thai/Latin SDF glyphs from APK assets into app storage on first run.
  Future<void> ensureBundledCoreInstalled() async {
    final dir = await getPacksDirectory();
    final target = File(p.join(dir.path, 'kk_8districts.mbtiles'));
    if (!await target.exists() || await target.length() == 0) {
      await _extractAssetToFile(bundledCoreAssetPath, target);
    }

    final fontDir = Directory(p.join(dir.path, 'fonts', bundledFontStack));
    if (!await fontDir.exists()) {
      await fontDir.create(recursive: true);
    }
    for (final rangeFile in bundledFontRanges) {
      final glyphTarget = File(p.join(fontDir.path, rangeFile));
      if (!await glyphTarget.exists() || await glyphTarget.length() == 0) {
        await _extractAssetToFile(
          'assets/map_packs/fonts/$bundledFontStack/$rangeFile',
          glyphTarget,
        );
      }
    }
  }

  Future<void> _extractAssetToFile(String assetPath, File target) async {
    try {
      final data = await rootBundle.load(assetPath);
      final bytes = data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
      final tmp = File('${target.path}.part');
      await tmp.writeAsBytes(bytes, flush: true);
      await tmp.rename(target.path);
    } catch (_) {
      // Asset not bundled (e.g. unit tests without Flutter asset bundle).
    }
  }

  Future<List<MapPackSpec>> loadCatalog({String? rawJsonOverride}) async {
    if (_catalogCache != null && rawJsonOverride == null) return _catalogCache!;
    final raw = rawJsonOverride ?? await rootBundle.loadString(catalogAssetPath);
    final decoded = jsonDecode(raw) as Map<String, dynamic>;
    final list = (decoded['packs'] as List)
        .map((e) => MapPackSpec.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList(growable: false);
    if (rawJsonOverride == null) _catalogCache = list;
    return list;
  }

  Future<String> getActivePackId() async {
    final stored = await _db.getSyncMeta(_metaActivePack);
    return (stored != null && stored.isNotEmpty) ? stored : defaultPackId;
  }

  Future<List<MapPackStatus>> listPackStatuses({String? rawJsonOverride}) async {
    if (rawJsonOverride == null) {
      await ensureBundledCoreInstalled();
    }
    final catalog = await loadCatalog(rawJsonOverride: rawJsonOverride);
    final activeId = await getActivePackId();
    final dir = await getPacksDirectory();

    final statuses = <MapPackStatus>[];
    for (final spec in catalog) {
      final file = File(p.join(dir.path, spec.fileName));
      final exists = await file.exists();
      final size = exists ? await file.length() : 0;
      statuses.add(
        MapPackStatus(
          spec: spec,
          installed: exists && size > 0,
          active: spec.id == activeId,
          filePath: file.path,
          sizeBytes: size,
        ),
      );
    }
    return statuses;
  }

  /// Copies a user-selected `.mbtiles` file into app storage for [packId].
  Future<File> importPackFile(String packId, File sourceFile, {bool activate = true}) async {
    final catalog = await loadCatalog();
    final spec = catalog.firstWhere((e) => e.id == packId);
    final dir = await getPacksDirectory();
    final target = File(p.join(dir.path, spec.fileName));

    if (p.canonicalize(sourceFile.path) != p.canonicalize(target.path)) {
      await sourceFile.copy(target.path);
    }
    if (activate) {
      await activatePack(packId);
    }
    return target;
  }

  Future<void> activatePack(String packId) async {
    await _db.setSyncMeta(_metaActivePack, packId);
  }

  Future<String> getPacksBaseUrl() async {
    final stored = await _db.getSyncMeta(metaPacksBaseUrl);
    return (stored != null && stored.trim().isNotEmpty) ? stored.trim() : defaultBaseUrl;
  }

  Future<void> setPacksBaseUrl(String url) async {
    await _db.setSyncMeta(metaPacksBaseUrl, url.trim().replaceAll(RegExp(r'/+$'), ''));
  }

  Future<bool> loadHighRamMode() async {
    final v = await _db.getSyncMeta(metaHighRamMode);
    final enabled = v == 'true';
    LowRamConfig.highRamMode = enabled;
    return enabled;
  }

  Future<void> setHighRamMode(bool enabled) async {
    LowRamConfig.highRamMode = enabled;
    await _db.setSyncMeta(metaHighRamMode, enabled ? 'true' : 'false');
  }

  Future<({bool installed, int sizeBytes})> getAddonFileStatus(String fileName) async {
    final dir = await getPacksDirectory();
    final file = File(p.join(dir.path, fileName));
    if (await file.exists()) {
      final len = await file.length();
      if (len > 500) return (installed: true, sizeBytes: len);
    }
    return (installed: false, sizeBytes: 0);
  }

  Future<File> downloadAddonFile(
    String fileName, {
    required String baseUrl,
    void Function(int received, int total)? onProgress,
    CancelToken? cancelToken,
  }) async {
    final cleanBase = baseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    final url = '$cleanBase/$fileName';
    final dir = await getPacksDirectory();
    final target = File(p.join(dir.path, fileName));
    final part = File('${target.path}.part');
    try {
      if (await part.exists()) await part.delete();
      await _dio.download(
        url,
        part.path,
        cancelToken: cancelToken,
        onReceiveProgress: onProgress,
        deleteOnError: true,
      );
      if (await target.exists()) await target.delete();
      await part.rename(target.path);
      return target;
    } catch (_) {
      if (await part.exists()) {
        try {
          await part.delete();
        } catch (_) {}
      }
      rethrow;
    }
  }

  Future<void> deleteAddonFile(String fileName) async {
    final dir = await getPacksDirectory();
    final file = File(p.join(dir.path, fileName));
    if (await file.exists()) await file.delete();
  }

  Future<({bool installed, int sizeBytes})> getProvinceRoadGraphStatus() =>
      getAddonFileStatus(provinceRoadGraphFileName);

  Future<File> downloadProvinceRoadGraph({
    required String baseUrl,
    void Function(int received, int total)? onProgress,
    CancelToken? cancelToken,
  }) =>
      downloadAddonFile(
        provinceRoadGraphFileName,
        baseUrl: baseUrl,
        onProgress: onProgress,
        cancelToken: cancelToken,
      );

  Future<void> deleteProvinceRoadGraph() => deleteAddonFile(provinceRoadGraphFileName);

  Future<({bool installed, int sizeBytes})> getIsanRoadGraphStatus() =>
      getAddonFileStatus(isanRoadGraphFileName);

  Future<File> downloadIsanRoadGraph({
    required String baseUrl,
    void Function(int received, int total)? onProgress,
    CancelToken? cancelToken,
  }) =>
      downloadAddonFile(
        isanRoadGraphFileName,
        baseUrl: baseUrl,
        onProgress: onProgress,
        cancelToken: cancelToken,
      );

  Future<void> deleteIsanRoadGraph() => deleteAddonFile(isanRoadGraphFileName);

  Future<({bool installed, int sizeBytes})> getIsanPoisStatus() =>
      getAddonFileStatus(isanPoisPackFileName);

  Future<Map<String, ({bool installed, int sizeBytes})>> getAllPoiPackStatuses() async {
    final result = <String, ({bool installed, int sizeBytes})>{};
    for (final spec in poiPackCatalog) {
      result[spec.id] = await getAddonFileStatus(spec.fileName);
    }
    return result;
  }

  /// Downloads any regional / All-Thailand POI pack (.json.gz) and imports it
  /// into SQLite `place_landmarks` in 1,000-row chunks without touching user pins.
  Future<int> downloadAndImportPoiPack(
    PoiPackSpec spec, {
    required String baseUrl,
    void Function(int received, int total)? onProgress,
    CancelToken? cancelToken,
  }) async {
    final file = await downloadAddonFile(
      spec.fileName,
      baseUrl: baseUrl,
      onProgress: onProgress,
      cancelToken: cancelToken,
    );
    final gzBytes = await file.readAsBytes();
    final rows = await compute(_decodePoiPackInIsolate, gzBytes);
    final companions = <PlaceLandmarksCompanion>[];
    for (final item in rows) {
      companions.add(
        PlaceLandmarksCompanion.insert(
          id: item.id,
          name: item.name,
          nameEn: Value(item.nameEn),
          placeType: Value(item.placeType),
          lat: item.lat,
          lng: item.lng,
        ),
      );
    }
    const chunkSize = 1000;
    for (var i = 0; i < companions.length; i += chunkSize) {
      final end = (i + chunkSize < companions.length) ? i + chunkSize : companions.length;
      await _db.seedLandmarksBatch(companions.sublist(i, end));
      // Yield to UI event loop between chunks so progress indicators never freeze.
      await Future<void>.delayed(Duration.zero);
    }
    return companions.length;
  }

  Future<void> deletePoiPack(PoiPackSpec spec) async {
    await deleteAddonFile(spec.fileName);
    // Escape LIKE wildcards: prefixes contain '_' (e.g. 'reg_n_') which would
    // also match 'reg_ne_...' and wipe other region packs.
    final escaped = spec.idPrefix
        .replaceAll(r'\', r'\\')
        .replaceAll('%', r'\%')
        .replaceAll('_', r'\_');
    await _db.customStatement(
      r"DELETE FROM place_landmarks WHERE id LIKE ? ESCAPE '\'",
      ['$escaped%'],
    );
    if (spec.id == 'poi_th_northeast') {
      await _db.customStatement(
        r"DELETE FROM place_landmarks WHERE id LIKE 'isan\_%' ESCAPE '\'",
      );
    }
  }

  /// Backward-compatible wrapper for Northeast Thailand POIs pack.
  Future<int> downloadAndImportIsanPois({
    required String baseUrl,
    void Function(int received, int total)? onProgress,
    CancelToken? cancelToken,
  }) =>
      downloadAndImportPoiPack(
        poiPackCatalog.firstWhere((e) => e.id == 'poi_th_northeast'),
        baseUrl: baseUrl,
        onProgress: onProgress,
        cancelToken: cancelToken,
      );

  Future<void> deleteIsanPoisPack() =>
      deletePoiPack(poiPackCatalog.firstWhere((e) => e.id == 'poi_th_northeast'));

  Future<Map<String, ({bool installed, int sizeBytes})>> getAllRoadGraphPackStatuses() async {
    final result = <String, ({bool installed, int sizeBytes})>{};
    for (final spec in roadGraphPackCatalog) {
      result[spec.id] = await getAddonFileStatus(spec.fileName);
    }
    return result;
  }

  Future<List<ProvinceRoadPackSpec>> loadProvinceRoadCatalog({String? rawJsonOverride}) async {
    if (_provinceRoadCatalogCache != null && rawJsonOverride == null) {
      return _provinceRoadCatalogCache!;
    }
    try {
      final raw = rawJsonOverride ?? await rootBundle.loadString(provinceRoadsCatalogAssetPath);
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      final list = (decoded['provinces'] as List)
          .map((e) => ProvinceRoadPackSpec.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList(growable: false);
      if (rawJsonOverride == null) _provinceRoadCatalogCache = list;
      return list;
    } catch (_) {
      return const [];
    }
  }

  Future<Map<String, ({bool installed, int sizeBytes})>> getAllProvinceRoadStatuses({
    String? rawJsonOverride,
  }) async {
    final catalog = await loadProvinceRoadCatalog(rawJsonOverride: rawJsonOverride);
    final result = <String, ({bool installed, int sizeBytes})>{};
    for (final spec in catalog) {
      result[spec.pcode] = await getAddonFileStatus(spec.fileName);
    }
    return result;
  }

  Future<File> downloadProvinceRoadPack(
    ProvinceRoadPackSpec spec, {
    required String baseUrl,
    void Function(int received, int total)? onProgress,
    CancelToken? cancelToken,
  }) =>
      downloadAddonFile(
        spec.fileName,
        baseUrl: baseUrl,
        onProgress: onProgress,
        cancelToken: cancelToken,
      );

  Future<void> deleteProvinceRoadPack(ProvinceRoadPackSpec spec) =>
      deleteAddonFile(spec.fileName);

  Future<File> downloadRoadGraphPack(
    RoadGraphPackSpec spec, {
    required String baseUrl,
    void Function(int received, int total)? onProgress,
    CancelToken? cancelToken,
  }) =>
      downloadAddonFile(
        spec.fileName,
        baseUrl: baseUrl,
        onProgress: onProgress,
        cancelToken: cancelToken,
      );

  Future<void> deleteRoadGraphPack(RoadGraphPackSpec spec) => deleteAddonFile(spec.fileName);

  Future<Map<String, ({bool installed, int sizeBytes})>> getAllBoundaryPackStatuses() async {
    final result = <String, ({bool installed, int sizeBytes})>{};
    for (final spec in boundaryPackCatalog) {
      result[spec.id] = await getAddonFileStatus(spec.plainFileName);
    }
    return result;
  }

  Future<File> downloadBoundaryPack(
    BoundaryPackSpec spec, {
    required String baseUrl,
    void Function(int received, int total)? onProgress,
    CancelToken? cancelToken,
  }) async {
    final gzFile = await downloadAddonFile(
      spec.gzFileName,
      baseUrl: baseUrl,
      onProgress: onProgress,
      cancelToken: cancelToken,
    );
    final dir = await getPacksDirectory();
    final plainFile = File(p.join(dir.path, spec.plainFileName));
    final decoded = gzip.decode(await gzFile.readAsBytes());
    await plainFile.writeAsBytes(decoded, flush: true);
    try {
      await gzFile.delete();
    } catch (_) {}
    return plainFile;
  }

  Future<void> deleteBoundaryPack(BoundaryPackSpec spec) async {
    await deleteAddonFile(spec.plainFileName);
    await deleteAddonFile(spec.gzFileName);
  }

  Future<({bool installed, int sizeBytes})> getBoundariesPackStatus() =>
      getAddonFileStatus(kkBoundariesPlainFileName);

  /// Downloads Khon Kaen Amphoe/Tambon GeoJSON boundaries (.geojson.gz) and
  /// unpacks to `.geojson` so MapLibre can render it natively from disk.
  Future<File> downloadBoundariesPack({
    required String baseUrl,
    void Function(int received, int total)? onProgress,
    CancelToken? cancelToken,
  }) async {
    final gzFile = await downloadAddonFile(
      kkBoundariesPackFileName,
      baseUrl: baseUrl,
      onProgress: onProgress,
      cancelToken: cancelToken,
    );
    final dir = await getPacksDirectory();
    final plainFile = File(p.join(dir.path, kkBoundariesPlainFileName));
    final decoded = gzip.decode(await gzFile.readAsBytes());
    await plainFile.writeAsBytes(decoded, flush: true);
    try {
      await gzFile.delete();
    } catch (_) {}
    return plainFile;
  }

  Future<void> deleteBoundariesPack() async {
    await deleteAddonFile(kkBoundariesPlainFileName);
    await deleteAddonFile(kkBoundariesPackFileName);
  }

  Future<({bool installed, int sizeBytes})> getOfflineSatelliteStatus() =>
      getAddonFileStatus(kk8SatellitePackFileName);

  Future<File> downloadOfflineSatellitePack({
    required String baseUrl,
    void Function(int received, int total)? onProgress,
    CancelToken? cancelToken,
  }) =>
      downloadAddonFile(
        kk8SatellitePackFileName,
        baseUrl: baseUrl,
        onProgress: onProgress,
        cancelToken: cancelToken,
      );

  Future<void> deleteOfflineSatellitePack() => deleteAddonFile(kk8SatellitePackFileName);

  Future<({bool installed, int sizeBytes})> getOfflineSatelliteHdStatus() =>
      getAddonFileStatus(kk8SatelliteHdPackFileName);

  Future<File> downloadOfflineSatelliteHdPack({
    required String baseUrl,
    void Function(int received, int total)? onProgress,
    CancelToken? cancelToken,
  }) =>
      downloadAddonFile(
        kk8SatelliteHdPackFileName,
        baseUrl: baseUrl,
        onProgress: onProgress,
        cancelToken: cancelToken,
      );

  Future<void> deleteOfflineSatelliteHdPack() => deleteAddonFile(kk8SatelliteHdPackFileName);

  /// Fetches `<baseUrl>/manifest.json` so the UI knows remote sizes & SHA-256 hashes.
  Future<Map<String, RemotePackMeta>> fetchRemoteManifest(String baseUrl) async {
    final cleanBase = baseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    if (cleanBase.isEmpty) return const {};
    final resp = await _dio.get<dynamic>(
      '$cleanBase/manifest.json',
      options: Options(responseType: ResponseType.plain),
    );
    final decoded = resp.data is String
        ? jsonDecode(resp.data as String) as Map<String, dynamic>
        : Map<String, dynamic>.from(resp.data as Map);
    final map = <String, RemotePackMeta>{};
    for (final raw in (decoded['packs'] as List?) ?? const []) {
      if (raw is! Map) continue;
      final id = raw['id']?.toString() ?? '';
      if (id.isEmpty) continue;
      map[id] = RemotePackMeta(
        id: id,
        fileName: raw['file_name']?.toString() ?? '$id.mbtiles',
        sizeBytes: (raw['size_bytes'] as num?)?.toInt() ?? 0,
        sha256: raw['sha256']?.toString() ?? '',
      );
    }
    return map;
  }

  /// Streams a remote `.mbtiles` file straight to disk (`.part`), verifies its
  /// SHA-256 checksum if provided, and atomically moves it into place.
  Future<File> downloadPack(
    String packId, {
    required String baseUrl,
    String? expectedSha256,
    void Function(int received, int total)? onProgress,
    CancelToken? cancelToken,
    bool activate = true,
    String? rawCatalogOverride,
  }) async {
    final catalog = await loadCatalog(rawJsonOverride: rawCatalogOverride);
    final spec = catalog.firstWhere((e) => e.id == packId);
    final cleanBase = baseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    final url = '$cleanBase/${spec.fileName}';

    final dir = await getPacksDirectory();
    final target = File(p.join(dir.path, spec.fileName));
    final partFile = File('${target.path}.part');

    try {
      if (await partFile.exists()) {
        await partFile.delete();
      }
      await _dio.download(
        url,
        partFile.path,
        cancelToken: cancelToken,
        onReceiveProgress: onProgress,
        deleteOnError: true,
      );

      if (expectedSha256 != null && expectedSha256.trim().isNotEmpty) {
        final digest = await sha256.bind(partFile.openRead()).first;
        if (digest.toString().toLowerCase() != expectedSha256.trim().toLowerCase()) {
          await partFile.delete();
          throw const FormatException('ไฟล์ที่ดาวน์โหลดไม่สมบูรณ์ (SHA-256 ไม่ตรงกัน) กรุณาลองใหม่');
        }
      }

      if (await target.exists()) {
        await target.delete();
      }
      await partFile.rename(target.path);

      if (activate) {
        await activatePack(packId);
      }
      return target;
    } catch (_) {
      if (await partFile.exists()) {
        try {
          await partFile.delete();
        } catch (_) {}
      }
      rethrow;
    }
  }

  Future<void> deletePack(String packId) async {
    final catalog = await loadCatalog();
    final spec = catalog.firstWhere((e) => e.id == packId);
    final dir = await getPacksDirectory();
    final target = File(p.join(dir.path, spec.fileName));
    if (await target.exists()) {
      await target.delete();
    }
    final activeId = await getActivePackId();
    if (activeId == packId && packId != defaultPackId) {
      await activatePack(defaultPackId);
    }
  }

  static const String esriSatelliteTileUrl =
      'https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/{z}/{y}/{x}';
  // Esri rural Thailand tiles are reliable up to z17; setting maxzoom=17 lets
  // MapLibre smoothly overzoom z17 imagery to z19 without blank tiles.
  static const int esriSatelliteMaxZoom = 17;

  static Map<String, dynamic> _onlineSatelliteSource() => {
        'type': 'raster',
        'tiles': [esriSatelliteTileUrl],
        'tileSize': 256,
        'maxzoom': esriSatelliteMaxZoom,
        'attribution': 'Tiles © Esri',
      };

  /// Resolves the currently active map pack and writes a device-local MapLibre
  /// style JSON pointing to its `.mbtiles` file (plus optional Esri Satellite
  /// raster imagery underneath offline roads & Thai labels when [satelliteMode] is true).
  ///
  /// When [satelliteOnline] is true the style prefers online Esri imagery
  /// (up to [esriSatelliteMaxZoom]) and, if an offline satellite pack exists,
  /// keeps it underneath as a fallback. When offline, the offline MBTiles pack
  /// (z10–z15) is used directly instead of failing on network tiles.
  Future<ActiveMapStyle> prepareActiveStyle({
    bool satelliteMode = false,
    bool darkMode = false,
    bool satelliteOnline = true,
    String? rawCatalogOverride,
    String? rawStyleTemplateOverride,
  }) async {
    final statuses = await listPackStatuses(rawJsonOverride: rawCatalogOverride);
    final activeStatus = statuses.firstWhere(
      (s) => s.active,
      orElse: () => statuses.first,
    );

    final dir = await getPacksDirectory();
    final styleFileName = satelliteMode
        ? 'active_style_satellite.json'
        : darkMode
            ? 'active_style_dark.json'
            : 'active_style.json';
    final styleFile = File(p.join(dir.path, styleFileName));

    final rawTemplate =
        rawStyleTemplateOverride ?? await rootBundle.loadString(styleTemplateAssetPath);
    final styleJson = jsonDecode(rawTemplate) as Map<String, dynamic>;

    if (activeStatus.installed) {
      final sources = Map<String, dynamic>.from((styleJson['sources'] as Map?) ?? const {});
      final osmLocal = Map<String, dynamic>.from((sources['osm_local'] as Map?) ?? const {});
      osmLocal['type'] = 'vector';
      osmLocal['url'] = 'mbtiles://${activeStatus.filePath}';
      sources['osm_local'] = osmLocal;

      if (satelliteMode) {
        final offlineSatFile = File(p.join(dir.path, kk8SatellitePackFileName));
        final hasOfflineSat = await offlineSatFile.exists() && await offlineSatFile.length() > 10000;
        final offlineSatHdFile = File(p.join(dir.path, kk8SatelliteHdPackFileName));
        final hasOfflineSatHd =
            await offlineSatHdFile.exists() && await offlineSatHdFile.length() > 10000;
        final offlineSource = {
          'type': 'raster',
          'url': 'mbtiles://${offlineSatFile.path}',
          'tileSize': 256,
          'minzoom': 10,
          'maxzoom': 15,
        };
        final offlineHdSource = {
          'type': 'raster',
          'url': 'mbtiles://${offlineSatHdFile.path}',
          'tileSize': 256,
          'minzoom': 16,
          'maxzoom': 17,
        };
        final useOfflineOnly = (hasOfflineSat || hasOfflineSatHd) && !satelliteOnline;
        if (useOfflineOnly) {
          if (hasOfflineSat) {
            sources['esri_satellite'] = offlineSource;
          }
          if (hasOfflineSatHd) {
            sources['satellite_offline_hd'] = offlineHdSource;
          }
        } else {
          sources['esri_satellite'] = _onlineSatelliteSource();
          if (hasOfflineSat) {
            sources['satellite_offline_fallback'] = offlineSource;
          }
          if (hasOfflineSatHd) {
            sources['satellite_offline_hd'] = offlineHdSource;
          }
        }
        final layers = ((styleJson['layers'] as List?) ?? const [])
            .map((e) {
              final layer = Map<String, dynamic>.from(e as Map);
              final id = (layer['id'] ?? '').toString();
              if (id == 'road-minor' || id == 'road-secondary' || id == 'road-primary-trunk') {
                final paint = Map<String, dynamic>.from((layer['paint'] as Map?) ?? const {});
                paint['line-opacity'] = 0.72;
                layer['paint'] = paint;
              }
              return layer;
            })
            .where((l) => l['id'] != 'water') // let real satellite water show through
            .toList();
        // Insert satellite raster layer(s) right after background
        var insertIdx = layers.isNotEmpty && layers.first['id'] == 'background' ? 1 : 0;
        if (useOfflineOnly) {
          if (hasOfflineSat) {
            layers.insert(insertIdx++, {
              'id': 'satellite-imagery',
              'type': 'raster',
              'source': 'esri_satellite',
              'paint': {'raster-opacity': 1.0},
            });
          }
          if (hasOfflineSatHd) {
            layers.insert(insertIdx++, {
              'id': 'satellite-imagery-hd',
              'type': 'raster',
              'source': 'satellite_offline_hd',
              'minzoom': 15.5,
              'paint': {'raster-opacity': 1.0},
            });
          }
        } else {
          if (hasOfflineSat) {
            layers.insert(insertIdx++, {
              'id': 'satellite-imagery-offline-fallback',
              'type': 'raster',
              'source': 'satellite_offline_fallback',
              'paint': {'raster-opacity': 1.0},
            });
          }
          if (hasOfflineSatHd) {
            layers.insert(insertIdx++, {
              'id': 'satellite-imagery-offline-hd-fallback',
              'type': 'raster',
              'source': 'satellite_offline_hd',
              'minzoom': 15.5,
              'paint': {'raster-opacity': 1.0},
            });
          }
          layers.insert(insertIdx++, {
            'id': 'satellite-imagery',
            'type': 'raster',
            'source': 'esri_satellite',
            'paint': {'raster-opacity': 1.0},
          });
        }
        styleJson['layers'] = layers;
      }

      if (darkMode && !satelliteMode) {
        final layers = ((styleJson['layers'] as List?) ?? const [])
            .map((e) => _applyDarkThemeToLayer(Map<String, dynamic>.from(e as Map)))
            .toList();
        styleJson['layers'] = layers;
      }

      // Optional Amphoe & Tambon administrative boundary overlays (Khon Kaen + any installed regions)
      final layers = ((styleJson['layers'] as List?) ?? const [])
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();
      var addedBoundary = false;
      for (final bSpec in boundaryPackCatalog) {
        final bFile = File(p.join(dir.path, bSpec.plainFileName));
        if (await bFile.exists() && await bFile.length() > 500) {
          final srcId = 'admin_${bSpec.id}';
          sources[srcId] = {
            'type': 'geojson',
            'data': 'file://${bFile.path}',
          };
          layers.addAll([
            {
              'id': '$srcId-tambon-line',
              'type': 'line',
              'source': srcId,
              'filter': ['==', ['get', 'level'], 'tambon'],
              'minzoom': 10.5,
              'paint': {
                'line-color': (satelliteMode || darkMode) ? '#f48fb1' : '#7b1fa2',
                'line-width': 1.3,
                'line-dasharray': [3, 2],
                'line-opacity': 0.85,
              },
            },
            {
              'id': '$srcId-district-line',
              'type': 'line',
              'source': srcId,
              'filter': ['==', ['get', 'level'], 'district'],
              'minzoom': 8.0,
              'paint': {
                'line-color': (satelliteMode || darkMode) ? '#ffd54f' : '#4a148c',
                'line-width': 2.2,
                'line-opacity': 0.9,
              },
            },
          ]);
          addedBoundary = true;
        }
      }
      if (addedBoundary) {
        styleJson['layers'] = layers;
      }

      styleJson['sources'] = sources;

      final fontsDir = Directory(p.join(dir.path, 'fonts'));
      if (await fontsDir.exists()) {
        styleJson['glyphs'] = 'file://${fontsDir.path}/{fontstack}/{range}.pbf';
      } else {
        styleJson.remove('glyphs');
      }
    } else if (satelliteMode) {
      styleJson['sources'] = {
        'esri_satellite': _onlineSatelliteSource(),
      };
      styleJson.remove('glyphs');
      styleJson['layers'] = [
        {
          'id': 'background',
          'type': 'background',
          'paint': {'background-color': '#1a1a1a'},
        },
        {
          'id': 'satellite-imagery',
          'type': 'raster',
          'source': 'esri_satellite',
        },
      ];
    } else {
      // Offline-safe fallback canvas when no .mbtiles file has been imported yet.
      styleJson['sources'] = <String, dynamic>{};
      styleJson.remove('glyphs');
      styleJson['layers'] = [
        {
          'id': 'background',
          'type': 'background',
          'paint': {'background-color': darkMode ? '#141923' : '#f4f1ea'},
        }
      ];
    }

    await styleFile.writeAsString(jsonEncode(styleJson), flush: true);
    return ActiveMapStyle(
      stylePath: styleFile.path,
      pack: activeStatus.spec,
      hasOfflineTiles: activeStatus.installed,
    );
  }

  static Map<String, dynamic> _applyDarkThemeToLayer(Map<String, dynamic> layer) {
    final id = (layer['id'] ?? '').toString().toLowerCase();
    final type = (layer['type'] ?? '').toString().toLowerCase();
    final paint = Map<String, dynamic>.from((layer['paint'] as Map?) ?? const {});

    if (type == 'background') {
      paint['background-color'] = '#141923';
    } else if (type == 'fill') {
      if (id.contains('water')) {
        paint['fill-color'] = '#0d2238';
      } else if (id.contains('park') || id.contains('green') || id.contains('landcover')) {
        paint['fill-color'] = '#1a2b22';
      } else if (id.contains('building')) {
        paint['fill-color'] = '#232a36';
      } else {
        paint['fill-color'] = '#1b2230';
      }
    } else if (type == 'line') {
      if (id.contains('water')) {
        paint['line-color'] = '#163a5f';
      } else if (id.contains('motorway') || id.contains('trunk') || id.contains('major')) {
        paint['line-color'] = '#eab308';
      } else if (id.contains('primary') || id.contains('secondary')) {
        paint['line-color'] = '#94a3b8';
      } else if (id.contains('road') || id.contains('street') || id.contains('minor')) {
        paint['line-color'] = '#475569';
      }
    } else if (type == 'symbol') {
      paint['text-color'] = '#e2e8f0';
      paint['text-halo-color'] = '#0f172a';
      paint['text-halo-width'] = 1.4;
    }

    layer['paint'] = paint;
    return layer;
  }
}

class _ParsedPoiRow {
  const _ParsedPoiRow({
    required this.id,
    required this.name,
    required this.nameEn,
    required this.placeType,
    required this.lat,
    required this.lng,
  });

  final String id;
  final String name;
  final String nameEn;
  final String placeType;
  final double lat;
  final double lng;
}

List<_ParsedPoiRow> _decodePoiPackInIsolate(Uint8List gzBytes) {
  final rawJson = utf8.decode(gzip.decode(gzBytes));
  final list = jsonDecode(rawJson) as List<dynamic>;
  final out = <_ParsedPoiRow>[];
  for (final item in list) {
    if (item is! Map) continue;
    final id = item['id']?.toString() ?? '';
    final name = item['name']?.toString() ?? '';
    final lat = (item['lat'] as num?)?.toDouble();
    final lng = (item['lng'] as num?)?.toDouble();
    if (id.isEmpty || name.isEmpty || lat == null || lng == null) continue;
    out.add(
      _ParsedPoiRow(
        id: id,
        name: name,
        nameEn: item['name_en']?.toString() ?? '',
        placeType: item['place_type']?.toString() ?? 'village',
        lat: lat,
        lng: lng,
      ),
    );
  }
  return out;
}
