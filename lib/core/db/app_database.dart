import 'dart:io';
import 'dart:math';
import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import '../config/low_ram_config.dart';
import '../map/landmark_deduplicator.dart';
import '../search/smart_search_helper.dart';

part 'app_database.g.dart';

class HousePins extends Table {
  TextColumn get id => text()();
  IntColumn get version => integer().withDefault(const Constant(1))();
  TextColumn get houseNo => text()();
  TextColumn get moo => text().withDefault(const Constant(''))();
  TextColumn get roadOrSoi => text().withDefault(const Constant(''))();
  TextColumn get subdistrict => text().withDefault(const Constant(''))();
  TextColumn get district => text().withDefault(const Constant(''))();
  TextColumn get province => text().withDefault(const Constant('ขอนแก่น'))();
  TextColumn get zoneCode => text().nullable()();
  TextColumn get refCode => text().nullable()();
  RealColumn get lat => real()();
  RealColumn get lng => real()();
  RealColumn get gpsAccuracy => real().nullable()();
  TextColumn get visitStatus => text().withDefault(const Constant('PENDING_VISIT'))();
  TextColumn get note => text().withDefault(const Constant(''))();
  TextColumn get photoPath => text().nullable()();
  TextColumn get photoDriveId => text().nullable()();
  TextColumn get assignee => text().withDefault(const Constant(''))();
  TextColumn get recipientName => text().withDefault(const Constant(''))();
  TextColumn get recipientRole => text().withDefault(const Constant(''))();
  TextColumn get syncStatus => text().withDefault(const Constant('PENDING'))();
  DateTimeColumn get deletedAt => dateTime().nullable()();
  DateTimeColumn get updatedAt => dateTime()();

  @override
  Set<Column> get primaryKey => {id};
}

class SyncMeta extends Table {
  TextColumn get key => text()();
  TextColumn get value => text()();

  @override
  Set<Column> get primaryKey => {key};
}

/// Read-only offline reference points (HDX Populated Places: villages/towns)
/// kept separate from [HousePins] so they never pollute sync queues or visit counts.
class PlaceLandmarks extends Table {
  TextColumn get id => text()();
  TextColumn get name => text()();
  TextColumn get nameEn => text().withDefault(const Constant(''))();
  TextColumn get placeType => text().withDefault(const Constant('village'))();
  /// Full soi name from the map pack (e.g. `ซอย ประชาคมร่วมใจ 1`); empty if none.
  TextColumn get soi => text().withDefault(const Constant(''))();
  /// Full road/highway name (e.g. `ถนนมิตรภาพ`, `ทางหลวงแผ่นดินหมายเลข 2440`).
  TextColumn get road => text().withDefault(const Constant(''))();
  RealColumn get lat => real()();
  RealColumn get lng => real()();

  @override
  Set<Column> get primaryKey => {id};
}

/// Multi-visit history timeline per house pin (supports multiple photos & revisits).
class VisitLogs extends Table {
  TextColumn get id => text()();
  TextColumn get pinId => text()();
  TextColumn get visitStatus => text().withDefault(const Constant('VISITED'))();
  TextColumn get note => text().withDefault(const Constant(''))();
  TextColumn get photoPath => text().nullable()();
  TextColumn get assignee => text().withDefault(const Constant(''))();
  DateTimeColumn get visitedAt => dateTime()();

  @override
  Set<Column> get primaryKey => {id};
}

/// Recorded field-trip breadcrumb tracks for GPX/KML export & mileage reporting.
class TripLogs extends Table {
  TextColumn get id => text()();
  TextColumn get title => text()();
  DateTimeColumn get startedAt => dateTime()();
  DateTimeColumn get endedAt => dateTime().nullable()();
  RealColumn get distanceKm => real().withDefault(const Constant(0.0))();
  IntColumn get durationMinutes => integer().withDefault(const Constant(0))();
  TextColumn get pointsJson => text().withDefault(const Constant('[]'))();
  TextColumn get assignee => text().withDefault(const Constant(''))();

  @override
  Set<Column> get primaryKey => {id};
}

@DriftDatabase(tables: [HousePins, SyncMeta, PlaceLandmarks, VisitLogs, TripLogs])
class AppDatabase extends _$AppDatabase {
  AppDatabase([QueryExecutor? executor]) : super(executor ?? _openConnection());

  @override
  int get schemaVersion => 7;

  @override
  MigrationStrategy get migration => MigrationStrategy(
        onCreate: (m) async {
          await m.createAll();
          await customStatement('''
            CREATE INDEX IF NOT EXISTS idx_house_pins_zone_sync
            ON house_pins(zone_code, sync_status);
          ''');
          await customStatement('''
            CREATE INDEX IF NOT EXISTS idx_house_pins_lat_lng
            ON house_pins(lat, lng);
          ''');
          await customStatement('''
            CREATE VIRTUAL TABLE IF NOT EXISTS house_pins_fts USING fts5(
              house_no, moo, road_or_soi, subdistrict, district, note, ref_code,
              content='house_pins', content_rowid='rowid',
              tokenize='unicode61 remove_diacritics 0'
            );
          ''');
          await customStatement('''
            CREATE TRIGGER IF NOT EXISTS house_pins_ai AFTER INSERT ON house_pins BEGIN
              INSERT INTO house_pins_fts(rowid, house_no, moo, road_or_soi, subdistrict, district, note, ref_code)
              VALUES (new.rowid, new.house_no, new.moo, new.road_or_soi, new.subdistrict, new.district, new.note, new.ref_code);
            END;
          ''');
          await customStatement('''
            CREATE TRIGGER IF NOT EXISTS house_pins_ad AFTER DELETE ON house_pins BEGIN
              INSERT INTO house_pins_fts(house_pins_fts, rowid, house_no, moo, road_or_soi, subdistrict, district, note, ref_code)
              VALUES ('delete', old.rowid, old.house_no, old.moo, old.road_or_soi, old.subdistrict, old.district, old.note, old.ref_code);
            END;
          ''');
          await customStatement('''
            CREATE TRIGGER IF NOT EXISTS house_pins_au AFTER UPDATE ON house_pins BEGIN
              INSERT INTO house_pins_fts(house_pins_fts, rowid, house_no, moo, road_or_soi, subdistrict, district, note, ref_code)
              VALUES ('delete', old.rowid, old.house_no, old.moo, old.road_or_soi, old.subdistrict, old.district, old.note, old.ref_code);
              INSERT INTO house_pins_fts(rowid, house_no, moo, road_or_soi, subdistrict, district, note, ref_code)
              VALUES (new.rowid, new.house_no, new.moo, new.road_or_soi, new.subdistrict, new.district, new.note, new.ref_code);
            END;
          ''');
          await _createLandmarksFts();
        },
        onUpgrade: (m, from, to) async {
          if (from < 2) {
            await m.createTable(placeLandmarks);
            await _createLandmarksFts();
          }
          if (from < 3) {
            await customStatement('''
              CREATE INDEX IF NOT EXISTS idx_place_landmarks_lat_lng
              ON place_landmarks(lat, lng);
            ''');
          }
          if (from < 4) {
            await m.addColumn(housePins, housePins.assignee);
            await m.createTable(visitLogs);
            await m.createTable(tripLogs);
            await customStatement('''
              CREATE INDEX IF NOT EXISTS idx_visit_logs_pin_time
              ON visit_logs(pin_id, visited_at DESC);
            ''');
          }
          if (from >= 2 && from < 5) {
            await m.addColumn(placeLandmarks, placeLandmarks.soi);
            await m.addColumn(placeLandmarks, placeLandmarks.road);
          }
          if (from < 6) {
            await m.addColumn(housePins, housePins.recipientName);
            await m.addColumn(housePins, housePins.recipientRole);
          }
          if (from < 7) {
            await customStatement('''
              CREATE INDEX IF NOT EXISTS idx_place_landmarks_type_lat_lng
              ON place_landmarks(place_type, lat, lng);
            ''');
            await customStatement('''
              CREATE INDEX IF NOT EXISTS idx_house_pins_lat_lng
              ON house_pins(lat, lng);
            ''');
          }
        },
      );

  Future<void> _createLandmarksFts() async {
    await customStatement('''
      CREATE INDEX IF NOT EXISTS idx_place_landmarks_lat_lng
      ON place_landmarks(lat, lng);
    ''');
    await customStatement('''
      CREATE INDEX IF NOT EXISTS idx_place_landmarks_type_lat_lng
      ON place_landmarks(place_type, lat, lng);
    ''');
    await customStatement('''
      CREATE VIRTUAL TABLE IF NOT EXISTS place_landmarks_fts USING fts5(
        name, name_en, place_type,
        content='place_landmarks', content_rowid='rowid',
        tokenize='unicode61 remove_diacritics 0'
      );
    ''');
    await customStatement('''
      CREATE TRIGGER IF NOT EXISTS place_landmarks_ai AFTER INSERT ON place_landmarks BEGIN
        INSERT INTO place_landmarks_fts(rowid, name, name_en, place_type)
        VALUES (new.rowid, new.name, new.name_en, new.place_type);
      END;
    ''');
    await customStatement('''
      CREATE TRIGGER IF NOT EXISTS place_landmarks_ad AFTER DELETE ON place_landmarks BEGIN
        INSERT INTO place_landmarks_fts(place_landmarks_fts, rowid, name, name_en, place_type)
        VALUES ('delete', old.rowid, old.name, old.name_en, old.place_type);
      END;
    ''');
    await customStatement('''
      CREATE TRIGGER IF NOT EXISTS place_landmarks_au AFTER UPDATE ON place_landmarks BEGIN
        INSERT INTO place_landmarks_fts(place_landmarks_fts, rowid, name, name_en, place_type)
        VALUES ('delete', old.rowid, old.name, old.name_en, old.place_type);
        INSERT INTO place_landmarks_fts(rowid, name, name_en, place_type)
        VALUES (new.rowid, new.name, new.name_en, new.place_type);
      END;
    ''');
  }

  /// Smart multi-token search across house_no, moo, road_or_soi, subdistrict,
  /// district, and note — supports Thai abbreviations ("ม.4", "ต.เมืองพล") and
  /// order-independent multi-word queries ("123 ม.4 เมืองพล").
  Future<List<HousePin>> searchPins(String rawQuery, {int limit = LowRamConfig.searchLimit}) async {
    final trimmed = rawQuery.trim();
    if (trimmed.isEmpty) return [];

    final groups = SmartSearchHelper.expandTokenGroups(trimmed);
    if (groups.isEmpty) return [];

    // Try fast FTS5 first for single-token plain queries
    if (groups.length == 1 && groups.first.length == 1) {
      final ftsQuery = '"${trimmed.replaceAll('"', '""')}"*';
      final ftsRows = await customSelect(
        '''
        SELECT hp.* FROM house_pins hp
        JOIN house_pins_fts fts ON fts.rowid = hp.rowid
        WHERE house_pins_fts MATCH ? AND hp.deleted_at IS NULL
        ORDER BY bm25(house_pins_fts)
        LIMIT ?
        ''',
        variables: [Variable.withString(ftsQuery), Variable.withInt(limit)],
        readsFrom: {housePins},
      ).get();
      if (ftsRows.isNotEmpty) {
        return ftsRows.map((r) => housePins.map(r.data)).toList();
      }
    }

    const haystack =
        "(hp.house_no || ' ม.' || hp.moo || ' ' || hp.road_or_soi || ' ต.' || hp.subdistrict || ' อ.' || hp.district || ' ' || hp.recipient_name || ' ' || hp.recipient_role || ' ' || hp.note)";
    final whereClauses = <String>['hp.deleted_at IS NULL'];
    final vars = <Variable<Object>>[];
    for (final group in groups) {
      final orParts = <String>[];
      for (final term in group) {
        orParts.add('$haystack LIKE ?');
        vars.add(Variable.withString('%$term%'));
      }
      whereClauses.add('(${orParts.join(' OR ')})');
    }
    vars.add(Variable.withInt(limit));

    final rows = await customSelect(
      '''
      SELECT hp.* FROM house_pins hp
      WHERE ${whereClauses.join(' AND ')}
      ORDER BY hp.updated_at DESC
      LIMIT ?
      ''',
      variables: vars,
      readsFrom: {housePins},
    ).get();

    return rows.map((r) => housePins.map(r.data)).toList();
  }

  /// Queries non-deleted pins inside the map viewport bounding box, capped by
  /// [LowRamConfig.maxViewportPins] to keep RAM usage predictable on 2-4 GB devices.
  Future<List<HousePin>> getPinsInBounds({
    required double south,
    required double west,
    required double north,
    required double east,
    String? zoneCode,
    String? visitStatus,
    String? district,
    String? subdistrict,
    String? assignee,
    int limit = LowRamConfig.maxViewportPins,
  }) {
    final query = select(housePins)
      ..where((t) {
        Expression<bool> expr = t.deletedAt.isNull() &
            t.lat.isBetweenValues(south, north) &
            t.lng.isBetweenValues(west, east);
        if (zoneCode != null && zoneCode.isNotEmpty) {
          expr = expr & t.zoneCode.equals(zoneCode);
        }
        if (visitStatus != null && visitStatus.isNotEmpty) {
          expr = expr & t.visitStatus.equals(visitStatus);
        }
        if (district != null && district.isNotEmpty) {
          expr = expr & t.district.equals(district);
        }
        if (subdistrict != null && subdistrict.isNotEmpty) {
          expr = expr & t.subdistrict.equals(subdistrict);
        }
        if (assignee != null && assignee.isNotEmpty) {
          expr = expr & t.assignee.equals(assignee);
        }
        return expr;
      })
      ..orderBy([(t) => OrderingTerm.desc(t.updatedAt)])
      ..limit(limit);
    return query.get();
  }

  Future<HousePin?> getPinById(String id) {
    return (select(housePins)..where((t) => t.id.equals(id))).getSingleOrNull();
  }

  Future<List<HousePin>> getAllActivePins() {
    return (select(housePins)..where((t) => t.deletedAt.isNull())).get();
  }

  Future<List<HousePin>> getPendingSyncPins({int limit = LowRamConfig.syncBatchSize}) {
    return (select(housePins)
          ..where((t) => t.syncStatus.equals('PENDING'))
          ..orderBy([(t) => OrderingTerm.asc(t.updatedAt)])
          ..limit(limit))
        .get();
  }

  Future<List<HousePin>> getPendingPhotoPins({int limit = 10}) {
    return (select(housePins)
          ..where((t) =>
              t.deletedAt.isNull() &
              t.photoPath.isNotNull() &
              t.photoDriveId.isNull())
          ..orderBy([(t) => OrderingTerm.asc(t.updatedAt)])
          ..limit(limit))
        .get();
  }

  Future<List<HousePin>> getConflictedPins() {
    return (select(housePins)
          ..where((t) => t.syncStatus.equals('CONFLICT'))
          ..orderBy([(t) => OrderingTerm.desc(t.updatedAt)]))
        .get();
  }

  Future<void> upsertPin(HousePinsCompanion entry) {
    return into(housePins).insertOnConflictUpdate(entry);
  }

  Future<void> upsertPinsBatch(List<HousePinsCompanion> entries) async {
    if (entries.isEmpty) return;
    await batch((b) {
      b.insertAllOnConflictUpdate(housePins, entries);
    });
  }

  Future<String?> getSyncMeta(String key) async {
    final row = await (select(syncMeta)..where((t) => t.key.equals(key))).getSingleOrNull();
    return row?.value;
  }

  Future<void> setSyncMeta(String key, String value) {
    return into(syncMeta).insertOnConflictUpdate(
      SyncMetaCompanion.insert(key: key, value: value),
    );
  }

  Future<int> countLandmarks() async {
    final row = await customSelect('SELECT COUNT(*) AS c FROM place_landmarks').getSingle();
    return row.read<int>('c');
  }

  Future<void> seedLandmarksBatch(List<PlaceLandmarksCompanion> entries) async {
    if (entries.isEmpty) return;
    await batch((b) {
      b.insertAllOnConflictUpdate(placeLandmarks, entries);
    });
  }

  /// Atomically replaces core landmark rows (preserving installed add-on packs
  /// `thv_*`, `reg_*`, `isan_*` and Court Pin Map village overrides `cpm_ov_*`)
  /// inside a single transaction, so stale/deleted core POIs never linger as ghosts.
  Future<void> reseedLandmarks(List<PlaceLandmarksCompanion> entries) async {
    await transaction(() async {
      await customStatement(
        "DELETE FROM place_landmarks "
        "WHERE id NOT LIKE 'thv\\_%' ESCAPE '\\' "
        "AND id NOT LIKE 'reg\\_%' ESCAPE '\\' "
        "AND id NOT LIKE 'isan\\_%' ESCAPE '\\' "
        "AND id NOT LIKE 'cpm\\_ov\\_%' ESCAPE '\\'",
      );
      if (entries.isNotEmpty) {
        await batch((b) {
          b.insertAllOnConflictUpdate(placeLandmarks, entries);
        });
      }
    });
  }

  Future<PlaceLandmark?> getLandmarkById(String id) {
    return (select(placeLandmarks)..where((t) => t.id.equals(id))).getSingleOrNull();
  }

  /// Queries POIs (and optional village/community points when `'village'` is in
  /// [categories]) inside the visible map viewport, capped for low-RAM devices.
  Future<List<PlaceLandmark>> getPoisInBounds({
    required double south,
    required double west,
    required double north,
    required double east,
    Set<String>? categories,
    int limit = 150,
  }) async {
    final List<String> dbTypes;
    if (categories == null) {
      dbTypes = poiCategories;
    } else {
      if (categories.isEmpty) return const [];
      dbTypes = <String>[];
      for (final c in categories) {
        if (c == 'village') {
          dbTypes.addAll(const [
            'moo_village',
            'community',
            'village',
            'hamlet',
            'town',
            'suburb',
            'neighbourhood',
            'quarter',
          ]);
        } else {
          dbTypes.add(c);
        }
      }
    }
    final raw = await (select(placeLandmarks)
          ..where((t) =>
              t.lat.isBetweenValues(south, north) &
              t.lng.isBetweenValues(west, east) &
              t.placeType.isIn(dbTypes))
          ..limit(limit * 2))
        .get();
    return LandmarkDeduplicator.deduplicate(raw, limit: limit);
  }

  static const List<String> poiCategories = [
    'justice',
    'government',
    'temple',
    'school',
    'fuel',
    'hospital',
    'market',
    'restaurant',
    'cafe',
    'lodging',
    'auto',
    'tourism',
  ];

  Future<List<PlaceLandmark>> searchLandmarks(
    String rawQuery, {
    String? category,
    double? nearLat,
    double? nearLng,
    int limit = LowRamConfig.searchLimit,
  }) async {
    final q = rawQuery.trim();
    final cat = (category == null || category.isEmpty) ? null : category;
    if (q.isEmpty && cat == null) return [];

    final sortByDistance = cat != null && nearLat != null && nearLng != null;

    String categorySql(String alias) {
      if (cat == null) return '';
      if (cat == 'village') {
        return " AND $alias.place_type NOT IN ('justice','government','temple','school','fuel','hospital','market','restaurant','cafe','lodging','auto','tourism')";
      }
      return ' AND $alias.place_type = ?';
    }

    List<Variable<Object>> categoryVars() {
      if (cat == null || cat == 'village') return const [];
      return [Variable.withString(cat)];
    }

    // Approximate squared distance in degrees adjusted by cos^2(16°) ≈ 0.923 for Thailand.
    const distOrderSql =
        '((pl.lat - ?) * (pl.lat - ?) + (pl.lng - ?) * (pl.lng - ?) * 0.923) ASC';

    List<Variable<Object>> distVars() => sortByDistance
        ? [
            Variable.withReal(nearLat),
            Variable.withReal(nearLat),
            Variable.withReal(nearLng),
            Variable.withReal(nearLng),
          ]
        : const [];

    if (q.isEmpty) {
      final orderSql = sortByDistance ? distOrderSql : 'pl.name ASC';
      final rows = await customSelect(
        '''
        SELECT * FROM place_landmarks pl
        WHERE 1=1${categorySql('pl')}
        ORDER BY $orderSql
        LIMIT ?
        ''',
        variables: [...categoryVars(), ...distVars(), Variable.withInt(limit * 2)],
        readsFrom: {placeLandmarks},
      ).get();
      return LandmarkDeduplicator.deduplicate(
        rows.map((r) => placeLandmarks.map(r.data)).toList(),
        limit: limit,
        preserveInputOrder: true,
      );
    }

    // Smart multi-token + Thai synonym search with prefix boost & proximity tie-break.
    final groups = SmartSearchHelper.expandTokenGroups(q);
    if (groups.isEmpty) return [];

    final whereParts = <String>['1=1${categorySql('pl')}'];
    final vars = <Variable<Object>>[...categoryVars()];
    for (final group in groups) {
      final orParts = <String>[];
      for (final term in group) {
        orParts.add('(pl.name LIKE ? OR pl.name_en LIKE ? OR pl.soi LIKE ? OR pl.road LIKE ?)');
        final pat = '%$term%';
        vars.add(Variable.withString(pat));
        vars.add(Variable.withString(pat));
        vars.add(Variable.withString(pat));
        vars.add(Variable.withString(pat));
      }
      whereParts.add('(${orParts.join(' OR ')})');
    }

    String orderSql;
    if (sortByDistance) {
      orderSql = distOrderSql;
      vars.addAll(distVars());
    } else if (nearLat != null && nearLng != null) {
      orderSql =
          'CASE WHEN pl.name LIKE ? OR pl.name_en LIKE ? THEN 0 ELSE 1 END ASC, $distOrderSql';
      final prefixPat = '${groups.first.first}%';
      vars.add(Variable.withString(prefixPat));
      vars.add(Variable.withString(prefixPat));
      vars.add(Variable.withReal(nearLat));
      vars.add(Variable.withReal(nearLat));
      vars.add(Variable.withReal(nearLng));
      vars.add(Variable.withReal(nearLng));
    } else {
      orderSql =
          'CASE WHEN pl.name LIKE ? OR pl.name_en LIKE ? THEN 0 ELSE 1 END ASC, pl.name ASC';
      final prefixPat = '${groups.first.first}%';
      vars.add(Variable.withString(prefixPat));
      vars.add(Variable.withString(prefixPat));
    }
    vars.add(Variable.withInt(limit * 2));

    final rows = await customSelect(
      '''
      SELECT * FROM place_landmarks pl
      WHERE ${whereParts.join(' AND ')}
      ORDER BY $orderSql
      LIMIT ?
      ''',
      variables: vars,
      readsFrom: {placeLandmarks},
    ).get();
    return LandmarkDeduplicator.deduplicate(
      rows.map((r) => placeLandmarks.map(r.data)).toList(),
      limit: limit,
      preserveInputOrder: true,
    );
  }

  /// Offline reverse-geocoding: finds the closest village/subdistrict in
  /// `place_landmarks` and parses its Thai `ม.`, `ต.`, `อ.` fields for prefill.
  Future<
      ({
        String villageName,
        String moo,
        String soi,
        String road,
        String subdistrict,
        String district,
        double distanceMeters,
      })?> findNearestVillageAddress(double lat, double lng) async {
    const delta = 0.08; // ~8.8 km bounding box around pin
    final candidates = await (select(placeLandmarks)
          ..where((t) =>
              t.lat.isBetweenValues(lat - delta, lat + delta) &
              t.lng.isBetweenValues(lng - delta, lng + delta) &
              t.placeType.isIn(const ['moo_village', 'subdistrict'])))
        .get();
    if (candidates.isEmpty) return null;

    PlaceLandmark? best;
    double bestMeters = double.infinity;
    for (final c in candidates) {
      final d = _haversineMeters(lat, lng, c.lat, c.lng);
      // Slight preference for moo_village (has exact moo number) when close.
      final weighted = c.placeType == 'moo_village' ? d : d + 400.0;
      if (weighted < bestMeters) {
        bestMeters = weighted;
        best = c;
      }
    }
    if (best == null) return null;

    final actualMeters = _haversineMeters(lat, lng, best.lat, best.lng);
    final name = best.name;
    final moo = RegExp(r'ม\.(\d+)').firstMatch(name)?.group(1) ?? '';
    final subdistrict = RegExp(r'ต\.([^\s()]+)').firstMatch(name)?.group(1) ?? '';
    final district = RegExp(r'อ\.([^\s()]+)').firstMatch(name)?.group(1) ?? '';
    final village = RegExp(r'^บ้าน([^\s]+)').firstMatch(name)?.group(1) ?? '';

    return (
      villageName: village.isNotEmpty ? 'บ้าน$village' : name,
      moo: moo,
      soi: best.soi.trim(),
      road: best.road.trim(),
      subdistrict: subdistrict,
      district: district,
      distanceMeters: actualMeters,
    );
  }

  // ---- Visit Logs (Multi-visit timeline & multi-photo per house pin) ----

  Future<List<VisitLog>> getVisitLogsForPin(String pinId) {
    return (select(visitLogs)
          ..where((t) => t.pinId.equals(pinId))
          ..orderBy([(t) => OrderingTerm.desc(t.visitedAt)]))
        .get();
  }

  Stream<List<VisitLog>> watchVisitLogsForPin(String pinId) {
    return (select(visitLogs)
          ..where((t) => t.pinId.equals(pinId))
          ..orderBy([(t) => OrderingTerm.desc(t.visitedAt)]))
        .watch();
  }

  Future<void> insertVisitLog(VisitLogsCompanion entry) {
    return into(visitLogs).insertOnConflictUpdate(entry);
  }

  Future<void> deleteVisitLog(String id) {
    return (delete(visitLogs)..where((t) => t.id.equals(id))).go();
  }

  // ---- Trip Logs (Field-trip GPS breadcrumb recordings) ----

  Future<List<TripLog>> getAllTripLogs() {
    return (select(tripLogs)..orderBy([(t) => OrderingTerm.desc(t.startedAt)])).get();
  }

  Stream<List<TripLog>> watchTripLogs() {
    return (select(tripLogs)..orderBy([(t) => OrderingTerm.desc(t.startedAt)])).watch();
  }

  Future<void> upsertTripLog(TripLogsCompanion entry) {
    return into(tripLogs).insertOnConflictUpdate(entry);
  }

  Future<void> deleteTripLog(String id) {
    return (delete(tripLogs)..where((t) => t.id.equals(id))).go();
  }

  static double _haversineMeters(double lat1, double lng1, double lat2, double lng2) {
    const r = 6371000.0;
    final dLat = (lat2 - lat1) * pi / 180.0;
    final dLng = (lng2 - lng1) * pi / 180.0;
    final a = sin(dLat / 2) * sin(dLat / 2) +
        cos(lat1 * pi / 180.0) * cos(lat2 * pi / 180.0) * sin(dLng / 2) * sin(dLng / 2);
    return 2 * r * atan2(sqrt(a), sqrt(1 - a));
  }
}

LazyDatabase _openConnection() {
  return LazyDatabase(() async {
    final dir = await getApplicationDocumentsDirectory();
    final file = File(p.join(dir.path, 'osm_pinmap.sqlite'));
    return NativeDatabase.createInBackground(
      file,
      setup: (rawDb) {
        rawDb.execute('PRAGMA journal_mode = WAL;');
        rawDb.execute('PRAGMA synchronous = NORMAL;');
        rawDb.execute('PRAGMA temp_store = MEMORY;');
        rawDb.execute('PRAGMA cache_size = ${LowRamConfig.sqliteCacheSizeKb};');
        rawDb.execute('PRAGMA mmap_size = ${LowRamConfig.sqliteMmapSize};');
      },
    );
  });
}
