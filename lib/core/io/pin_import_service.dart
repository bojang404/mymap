import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:archive/archive.dart';
import 'package:drift/drift.dart';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';
import 'package:xml/xml.dart';

import '../db/app_database.dart';
import '../io/thai_address_parser.dart';

enum DuplicateResolution { skip, overwrite, importAsNew }

class ImportedPin {
  const ImportedPin({
    this.id,
    required this.houseNo,
    this.moo = '',
    this.roadOrSoi = '',
    this.subdistrict = '',
    this.district = '',
    this.province = 'ขอนแก่น',
    this.zoneCode,
    this.refCode,
    required this.lat,
    required this.lng,
    this.gpsAccuracy,
    this.visitStatus = 'PENDING_VISIT',
    this.note = '',
    this.assignee = '',
    this.recipientName = '',
    this.recipientRole = '',
  });

  final String? id;
  final String houseNo;
  final String moo;
  final String roadOrSoi;
  final String subdistrict;
  final String district;
  final String province;
  final String? zoneCode;
  final String? refCode;
  final double lat;
  final double lng;
  final double? gpsAccuracy;
  final String visitStatus;
  final String note;
  final String assignee;
  final String recipientName;
  final String recipientRole;
}

class DuplicateMatch {
  const DuplicateMatch({
    required this.index,
    required this.incoming,
    required this.existing,
    required this.distanceMeters,
    required this.reason,
  });

  final int index;
  final ImportedPin incoming;
  final HousePin existing;
  final double distanceMeters;
  final String reason;
}

class ImportAnalysis {
  const ImportAnalysis({
    required this.fileName,
    required this.newPins,
    required this.duplicates,
    required this.skippedInvalidCoords,
  });

  final String fileName;
  final List<ImportedPin> newPins;
  final List<DuplicateMatch> duplicates;
  final int skippedInvalidCoords;

  int get totalValid => newPins.length + duplicates.length;
}

class ImportApplyResult {
  const ImportApplyResult({
    required this.inserted,
    required this.overwritten,
    required this.skipped,
  });

  final int inserted;
  final int overwritten;
  final int skipped;
}

/// Parses KMZ, KML, and CSV files (including `tools/geocode_to_drift_csv.py`
/// outputs), skips rows with blank/invalid coordinates, detects duplicates
/// against Drift, and applies user-approved resolutions in a single batch.
class PinImportService {
  PinImportService(this._db, {this.proximityThresholdMeters = 15.0});

  final AppDatabase _db;
  final double proximityThresholdMeters;
  final _uuid = const Uuid();

  Future<ImportAnalysis> analyzeFile(File file) async {
    final ext = p.extension(file.path).toLowerCase();
    final bytes = await file.readAsBytes();

    final ({List<ImportedPin> pins, int skipped}) parsed;
    if (ext == '.kmz') {
      parsed = parseKmzBytes(bytes);
    } else if (ext == '.kml') {
      parsed = parseKmlString(utf8.decode(bytes, allowMalformed: true));
    } else if (ext == '.csv') {
      parsed = parseCsvString(utf8.decode(bytes, allowMalformed: true));
    } else {
      throw UnsupportedError('ไม่รองรับไฟล์นามสกุล $ext (รองรับ .kmz, .kml, .csv)');
    }

    final enriched = await enrichMissingAddresses(parsed.pins);
    final existingPins = await _db.getAllActivePins();
    return deduplicate(
      fileName: p.basename(file.path),
      incoming: enriched,
      existing: existingPins,
      skippedInvalidCoords: parsed.skipped,
    );
  }

  /// Auto-fills missing `subdistrict` / `district` (and nearby `moo`), plus
  /// `roadOrSoi` when the nearest mapped place has soi/road names, using
  /// offline reverse-geocoding against `place_landmarks` for KML/KMZ/CSV rows
  /// that only contain a house number + coordinates.
  Future<List<ImportedPin>> enrichMissingAddresses(List<ImportedPin> pins) async {
    if (pins.isEmpty) return pins;
    final out = <ImportedPin>[];
    for (final pin in pins) {
      final needsAdmin = pin.subdistrict.isEmpty || pin.district.isEmpty;
      final needsRoad = pin.roadOrSoi.isEmpty;
      if (!needsAdmin && !needsRoad) {
        out.add(pin);
        continue;
      }
      final guess = await _db.findNearestVillageAddress(pin.lat, pin.lng);
      if (guess == null || (needsAdmin && guess.distanceMeters > 8000)) {
        out.add(pin);
        continue;
      }
      final guessedRoadOrSoi = combineRoadAndSoi(guess.soi, guess.road);
      final nearEnough = guess.distanceMeters <= 1500;
      out.add(
        ImportedPin(
          id: pin.id,
          houseNo: pin.houseNo,
          moo: (pin.moo.isEmpty && nearEnough) ? guess.moo : pin.moo,
          roadOrSoi: pin.roadOrSoi.isNotEmpty
              ? pin.roadOrSoi
              : (nearEnough ? guessedRoadOrSoi : ''),
          subdistrict: pin.subdistrict.isNotEmpty ? pin.subdistrict : guess.subdistrict,
          district: pin.district.isNotEmpty ? pin.district : guess.district,
          province: pin.province,
          zoneCode: pin.zoneCode,
          refCode: pin.refCode,
          lat: pin.lat,
          lng: pin.lng,
          gpsAccuracy: pin.gpsAccuracy,
          visitStatus: pin.visitStatus,
          note: pin.note,
          assignee: pin.assignee,
          recipientName: pin.recipientName,
          recipientRole: pin.recipientRole,
        ),
      );
    }
    return out;
  }

  ({List<ImportedPin> pins, int skipped}) parseKmzBytes(List<int> bytes) {
    final archive = ZipDecoder().decodeBytes(bytes);
    ArchiveFile? kmlFile;
    for (final f in archive) {
      if (!f.isFile) continue;
      final lower = f.name.toLowerCase();
      if (lower == 'doc.kml' || lower.endsWith('/doc.kml')) {
        kmlFile = f;
        break;
      }
      if (lower.endsWith('.kml') && kmlFile == null) {
        kmlFile = f;
      }
    }
    if (kmlFile == null) {
      throw const FormatException('ไม่พบไฟล์ .kml ภายในไฟล์ KMZ');
    }
    final content = utf8.decode(kmlFile.content as List<int>, allowMalformed: true);
    return parseKmlString(content);
  }

  ({List<ImportedPin> pins, int skipped}) parseKmlString(String kmlContent) {
    final doc = XmlDocument.parse(kmlContent);
    final pins = <ImportedPin>[];
    int skipped = 0;

    for (final el in doc.findAllElements('Placemark')) {
      final coordText = el.findAllElements('coordinates').firstOrNull?.innerText.trim() ?? '';
      final firstToken = coordText.split(RegExp(r'\s+')).firstOrNull ?? '';
      final parts = firstToken.split(',');
      if (parts.length < 2) {
        skipped++;
        continue;
      }
      final lng = double.tryParse(parts[0].trim());
      final lat = double.tryParse(parts[1].trim());
      if (!_isValidLatLng(lat, lng)) {
        skipped++;
        continue;
      }

      final extData = <String, String>{};
      for (final dataEl in el.findAllElements('Data')) {
        final key = dataEl.getAttribute('name')?.trim().toLowerCase();
        final val = dataEl.findElements('value').firstOrNull?.innerText.trim() ?? '';
        if (key != null && key.isNotEmpty) extData[key] = val;
      }
      for (final simpleEl in el.findAllElements('SimpleData')) {
        final key = simpleEl.getAttribute('name')?.trim().toLowerCase();
        final val = simpleEl.innerText.trim();
        if (key != null && key.isNotEmpty) extData[key] = val;
      }

      final rawName = el.findAllElements('name').firstOrNull?.innerText.trim() ?? '';
      final desc = el.findAllElements('description').firstOrNull?.innerText.trim() ?? '';
      final parsedName = _extractHouseAndMoo(rawName);
      final combinedText = '$rawName $desc';
      final guessedSub = RegExp(r'(?:ต\.|ตำบล)\s*([^\s,()]+)').firstMatch(combinedText)?.group(1)?.trim() ?? '';
      final guessedDist = RegExp(r'(?:อ\.|อำเภอ)\s*([^\s,()]+)').firstMatch(combinedText)?.group(1)?.trim() ?? '';

      pins.add(
        ImportedPin(
          id: _emptyToNull(extData['id']),
          houseNo: extData['house_no']?.isNotEmpty == true ? extData['house_no']! : parsedName.houseNo,
          moo: extData['moo']?.isNotEmpty == true ? extData['moo']! : parsedName.moo,
          roadOrSoi: extData['road_or_soi'] ?? '',
          subdistrict: extData['subdistrict']?.isNotEmpty == true ? extData['subdistrict']! : guessedSub,
          district: extData['district']?.isNotEmpty == true ? extData['district']! : guessedDist,
          province: extData['province']?.isNotEmpty == true ? extData['province']! : 'ขอนแก่น',
          zoneCode: _emptyToNull(extData['zone_code']),
          refCode: _emptyToNull(extData['ref_code']),
          lat: lat!,
          lng: lng!,
          visitStatus: extData['visit_status']?.isNotEmpty == true
              ? extData['visit_status']!
              : 'PENDING_VISIT',
          note: extData['note']?.isNotEmpty == true ? extData['note']! : desc,
        ),
      );
    }

    return (pins: pins, skipped: skipped);
  }

  ({List<ImportedPin> pins, int skipped}) parseCsvString(String rawCsv) {
    final cleaned = rawCsv.startsWith('\uFEFF') ? rawCsv.substring(1) : rawCsv;
    final rows = _parseCsvRows(cleaned);
    if (rows.length < 2) return (pins: const [], skipped: 0);

    final headers = rows.first.map((h) => h.trim().toLowerCase()).toList();
    String col(List<String> row, List<String> aliases) {
      for (final alias in aliases) {
        final idx = headers.indexOf(alias);
        if (idx >= 0 && idx < row.length) {
          final v = row[idx].trim();
          if (v.isNotEmpty) return v;
        }
      }
      return '';
    }

    final pins = <ImportedPin>[];
    int skipped = 0;

    for (var i = 1; i < rows.length; i++) {
      final row = rows[i];
      if (row.every((c) => c.trim().isEmpty)) continue;

      final lat = double.tryParse(col(row, ['lat', 'latitude', 'y']));
      final lng = double.tryParse(col(row, ['lng', 'lon', 'longitude', 'x']));
      // Guard from HANDOFF.md: skip rows with blank or invalid lat/lng.
      if (!_isValidLatLng(lat, lng)) {
        skipped++;
        continue;
      }

      final houseNo = col(row, ['house_no', 'houseno', 'บ้านเลขที่', 'name']);
      final roadOrSoiRaw = col(row, ['road_or_soi']);
      final soiCol = col(row, ['soi', 'ซอย']);
      final roadCol = col(row, ['road', 'ถนน']);
      final roadOrSoi = roadOrSoiRaw.isNotEmpty
          ? roadOrSoiRaw
          : (soiCol.isNotEmpty || roadCol.isNotEmpty
              ? combineRoadAndSoi(soiCol == '-' ? '' : soiCol, roadCol == '-' ? '' : roadCol)
              : '');

      // Support Court Pin Map CSV export columns (`black_case_number`, `red_case_number`,
      // `document_type`, `due_date`, `party_name`, `party_role`, `officer_name`, `delivery_status`)
      final refRaw = col(row, ['ref_code', 'ref', 'รหัสอ้างอิง']);
      final blackNo = col(row, ['black_case_number', 'เลขคดีดำ']);
      final redNo = col(row, ['red_case_number', 'เลขคดีแดง']);
      final refCode = refRaw.isNotEmpty
          ? refRaw
          : [
              if (blackNo.isNotEmpty) blackNo,
              if (redNo.isNotEmpty) 'แดง:$redNo',
            ].join(' / ');

      final docType = col(row, ['document_type', 'ประเภทหมาย']);
      final dueDate = col(row, ['due_date', 'วันครบกำหนด', 'วันนัด']);
      final rawNote = col(row, ['note', 'remark', 'หมายเหตุ', 'description']);
      final noteParts = <String>[
        if (docType.isNotEmpty && !rawNote.contains(docType)) docType,
        if (dueDate.isNotEmpty && !rawNote.contains(dueDate)) 'นัด/ครบกำหนด: $dueDate',
        if (rawNote.isNotEmpty) rawNote,
      ];

      final rawVisitStatus = col(row, ['visit_status']);
      final rawDeliveryStatus = col(row, ['delivery_status', 'สถานะการส่ง']);
      String resolvedVisitStatus = 'PENDING_VISIT';
      if (rawVisitStatus.isNotEmpty) {
        resolvedVisitStatus = rawVisitStatus;
      } else if (rawDeliveryStatus.isNotEmpty) {
        if (rawDeliveryStatus.contains('ส่งไม่ได้')) {
          resolvedVisitStatus = 'NOT_FOUND';
        } else if (rawDeliveryStatus.contains('ปิดหมาย') || rawDeliveryStatus.contains('ส่งได้')) {
          resolvedVisitStatus = 'VISITED';
        }
      }

      pins.add(
        ImportedPin(
          id: _emptyToNull(col(row, ['id', 'uuid'])),
          houseNo: houseNo.isNotEmpty ? houseNo : 'ไม่ระบุ',
          moo: col(row, ['moo', 'หมู่', 'หมู่ที่']),
          roadOrSoi: roadOrSoi,
          subdistrict: col(row, ['subdistrict', 'tambon', 'ตำบล']),
          district: col(row, ['district', 'amphoe', 'อำเภอ']),
          province: col(row, ['province', 'changwat', 'จังหวัด']).isNotEmpty
              ? col(row, ['province', 'changwat', 'จังหวัด'])
              : 'ขอนแก่น',
          zoneCode: _emptyToNull(col(row, ['zone_code', 'zone', 'โซน'])),
          refCode: _emptyToNull(refCode),
          lat: lat!,
          lng: lng!,
          gpsAccuracy: double.tryParse(col(row, ['gps_accuracy'])),
          visitStatus: resolvedVisitStatus,
          note: noteParts.join(' | '),
          assignee: col(row, ['officer_name', 'assignee', 'ผู้รับผิดชอบ', 'เจ้าหน้าที่']),
          recipientName: col(row, ['party_name', 'recipient_name', 'ชื่อคู่ความ', 'ผู้รับหมาย']),
          recipientRole: col(row, ['party_role', 'recipient_role', 'ฐานะ']),
        ),
      );
    }

    return (pins: pins, skipped: skipped);
  }

  ImportAnalysis deduplicate({
    required String fileName,
    required List<ImportedPin> incoming,
    required List<HousePin> existing,
    required int skippedInvalidCoords,
  }) {
    final byId = <String, HousePin>{for (final e in existing) e.id: e};
    final byRef = <String, HousePin>{
      for (final e in existing)
        if (e.refCode != null && e.refCode!.trim().isNotEmpty)
          e.refCode!.trim().toLowerCase(): e,
    };
    final byAddr = <String, HousePin>{
      for (final e in existing)
        if (_addressKey(e.houseNo, e.moo, e.subdistrict).isNotEmpty)
          _addressKey(e.houseNo, e.moo, e.subdistrict): e,
    };

    final newPins = <ImportedPin>[];
    final duplicates = <DuplicateMatch>[];

    for (final pin in incoming) {
      HousePin? matched;
      String reason = '';
      double dist = 0;

      if (pin.id != null && byId.containsKey(pin.id)) {
        matched = byId[pin.id];
        reason = 'รหัสหมุดซ้ำ (ID)';
      } else if (pin.refCode != null && byRef.containsKey(pin.refCode!.trim().toLowerCase())) {
        matched = byRef[pin.refCode!.trim().toLowerCase()];
        reason = 'รหัสอ้างอิงซ้ำ (Ref)';
      } else {
        final addrKey = _addressKey(pin.houseNo, pin.moo, pin.subdistrict);
        if (addrKey.isNotEmpty && byAddr.containsKey(addrKey)) {
          matched = byAddr[addrKey];
          reason = 'บ้านเลขที่/หมู่/ตำบลซ้ำ';
        }
      }

      if (matched != null) {
        dist = haversineMeters(pin.lat, pin.lng, matched.lat, matched.lng);
      } else {
        // Fallback: spatial proximity check within threshold.
        double bestDist = double.infinity;
        for (final e in existing) {
          // Fast bounding-box pre-filter (~0.0003 deg ≈ 33 m)
          if ((e.lat - pin.lat).abs() > 0.0003 || (e.lng - pin.lng).abs() > 0.0003) {
            continue;
          }
          final d = haversineMeters(pin.lat, pin.lng, e.lat, e.lng);
          if (d <= proximityThresholdMeters && d < bestDist) {
            bestDist = d;
            matched = e;
          }
        }
        if (matched != null) {
          dist = bestDist;
          reason = 'พิกัดใกล้กัน (${dist.toStringAsFixed(1)} ม.)';
        }
      }

      if (matched != null) {
        duplicates.add(
          DuplicateMatch(
            index: duplicates.length,
            incoming: pin,
            existing: matched,
            distanceMeters: dist,
            reason: reason,
          ),
        );
      } else {
        newPins.add(pin);
      }
    }

    return ImportAnalysis(
      fileName: fileName,
      newPins: newPins,
      duplicates: duplicates,
      skippedInvalidCoords: skippedInvalidCoords,
    );
  }

  Future<ImportApplyResult> applyImport(
    ImportAnalysis analysis,
    Map<int, DuplicateResolution> resolutions,
  ) async {
    final now = DateTime.now().toUtc();
    final companions = <HousePinsCompanion>[];
    int inserted = 0;
    int overwritten = 0;
    int skipped = 0;

    for (final pin in analysis.newPins) {
      companions.add(_toCompanion(pin, id: pin.id ?? _uuid.v4(), version: 1, now: now));
      inserted++;
    }

    for (final dup in analysis.duplicates) {
      final choice = resolutions[dup.index] ?? DuplicateResolution.skip;
      switch (choice) {
        case DuplicateResolution.skip:
          skipped++;
        case DuplicateResolution.overwrite:
          companions.add(
            _toCompanion(
              dup.incoming,
              id: dup.existing.id,
              version: dup.existing.version,
              now: now,
            ),
          );
          overwritten++;
        case DuplicateResolution.importAsNew:
          companions.add(_toCompanion(dup.incoming, id: _uuid.v4(), version: 1, now: now));
          inserted++;
      }
    }

    if (companions.isNotEmpty) {
      await _db.upsertPinsBatch(companions);
    }

    return ImportApplyResult(
      inserted: inserted,
      overwritten: overwritten,
      skipped: skipped,
    );
  }

  HousePinsCompanion _toCompanion(
    ImportedPin pin, {
    required String id,
    required int version,
    required DateTime now,
  }) {
    return HousePinsCompanion(
      id: Value(id),
      version: Value(version),
      houseNo: Value(pin.houseNo),
      moo: Value(pin.moo),
      roadOrSoi: Value(pin.roadOrSoi),
      subdistrict: Value(pin.subdistrict),
      district: Value(pin.district),
      province: Value(pin.province),
      zoneCode: Value(pin.zoneCode),
      refCode: Value(pin.refCode),
      lat: Value(pin.lat),
      lng: Value(pin.lng),
      gpsAccuracy: Value(pin.gpsAccuracy),
      visitStatus: Value(pin.visitStatus),
      note: Value(pin.note),
      assignee: Value(pin.assignee),
      recipientName: Value(pin.recipientName),
      recipientRole: Value(pin.recipientRole),
      syncStatus: const Value('PENDING'),
      updatedAt: Value(now),
    );
  }

  static bool _isValidLatLng(double? lat, double? lng) {
    if (lat == null || lng == null) return false;
    if (!lat.isFinite || !lng.isFinite) return false;
    return lat >= -90 && lat <= 90 && lng >= -180 && lng <= 180;
  }

  static String? _emptyToNull(String? v) {
    final t = v?.trim() ?? '';
    return t.isEmpty ? null : t;
  }

  static String _addressKey(String houseNo, String moo, String subdistrict) {
    final h = houseNo.trim().toLowerCase();
    if (h.isEmpty || h == 'ไม่ระบุ') return '';
    return '$h|${moo.trim().toLowerCase()}|${subdistrict.trim().toLowerCase()}';
  }

  static ({String houseNo, String moo}) _extractHouseAndMoo(String rawName) {
    final stripped = rawName.replaceFirst(RegExp(r'^บ้านเลขที่\s*'), '').trim();
    final mooMatch = RegExp(r'(?:ม\.|หมู่ที่|หมู่)\s*(\d+)').firstMatch(stripped);
    if (mooMatch != null) {
      final moo = mooMatch.group(1) ?? '';
      final houseNo = stripped.substring(0, mooMatch.start).trim();
      return (houseNo: houseNo.isNotEmpty ? houseNo : stripped, moo: moo);
    }
    return (houseNo: stripped.isNotEmpty ? stripped : 'ไม่ระบุ', moo: '');
  }

  /// Minimal RFC 4180 CSV parser supporting quoted commas and embedded newlines.
  static List<List<String>> _parseCsvRows(String input) {
    final rows = <List<String>>[];
    var row = <String>[];
    final buf = StringBuffer();
    bool inQuotes = false;

    for (var i = 0; i < input.length; i++) {
      final ch = input[i];
      if (inQuotes) {
        if (ch == '"') {
          if (i + 1 < input.length && input[i + 1] == '"') {
            buf.write('"');
            i++;
          } else {
            inQuotes = false;
          }
        } else {
          buf.write(ch);
        }
      } else {
        if (ch == '"') {
          inQuotes = true;
        } else if (ch == ',') {
          row.add(buf.toString());
          buf.clear();
        } else if (ch == '\r' || ch == '\n') {
          if (ch == '\r' && i + 1 < input.length && input[i + 1] == '\n') {
            i++;
          }
          row.add(buf.toString());
          buf.clear();
          rows.add(row);
          row = <String>[];
        } else {
          buf.write(ch);
        }
      }
    }

    if (buf.isNotEmpty || row.isNotEmpty) {
      row.add(buf.toString());
      rows.add(row);
    }
    return rows;
  }

  static double haversineMeters(double lat1, double lng1, double lat2, double lng2) {
    const r = 6371000.0;
    final dLat = _degToRad(lat2 - lat1);
    final dLng = _degToRad(lng2 - lng1);
    final a = sin(dLat / 2) * sin(dLat / 2) +
        cos(_degToRad(lat1)) * cos(_degToRad(lat2)) * sin(dLng / 2) * sin(dLng / 2);
    return 2 * r * atan2(sqrt(a), sqrt(1 - a));
  }

  static double _degToRad(double deg) => deg * pi / 180.0;
}
