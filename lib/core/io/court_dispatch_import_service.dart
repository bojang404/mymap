import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:drift/drift.dart' show Value;
import 'package:uuid/uuid.dart';
import 'package:xml/xml.dart';

import '../db/app_database.dart';
import '../routing/mission_queue_service.dart';
import '../routing/route_service.dart';
import 'thai_address_parser.dart';

enum DispatchCoordMatchKind {
  existingPin,
  government,
  village,
  subdistrict,
  none,
}

class CourtDispatchEntry {
  const CourtDispatchEntry({
    required this.id,
    required this.sourceSheet,
    required this.blackCaseNo,
    required this.redCaseNo,
    required this.docType,
    required this.recipientName,
    required this.recipientRole,
    required this.houseNo,
    required this.moo,
    required this.soi,
    required this.road,
    required this.subdistrict,
    required this.district,
    required this.officerName,
    required this.rawResult,
    required this.dueDate,
    this.lat,
    this.lng,
    this.matchedLabel = '',
    this.matchKind = DispatchCoordMatchKind.none,
    this.existingPinId,
    this.existingVisitStatus,
    this.isDuplicate = false,
  });

  final String id;
  final String sourceSheet;
  final String blackCaseNo;
  final String redCaseNo;
  final String docType;
  final String recipientName;
  final String recipientRole;
  final String houseNo;
  final String moo;
  final String soi;
  final String road;
  final String subdistrict;
  final String district;
  final String officerName;
  final String rawResult;
  final String dueDate;
  final double? lat;
  final double? lng;
  final String matchedLabel;
  final DispatchCoordMatchKind matchKind;
  final String? existingPinId;
  final String? existingVisitStatus;
  final bool isDuplicate;

  bool get hasCoords => lat != null && lng != null;
  bool get hasOriginalResult => rawResult.trim().isNotEmpty;
  bool get previouslyVisited => existingVisitStatus == 'VISITED';

  String get displayTitle {
    final addrHead = houseNo.isNotEmpty
        ? 'บ้านเลขที่ $houseNo${moo.isNotEmpty ? ' ม.$moo' : ''}'
        : (moo.isNotEmpty ? 'หมู่ $moo' : recipientName);
    return addrHead.isEmpty ? blackCaseNo : addrHead;
  }

  String get displaySubtitle {
    final parts = <String>[
      if (recipientName.isNotEmpty)
        '$recipientName${recipientRole.isNotEmpty ? ' ($recipientRole)' : ''}',
      if (subdistrict.isNotEmpty || district.isNotEmpty)
        '${subdistrict.isNotEmpty ? 'ต.$subdistrict ' : ''}${district.isNotEmpty ? 'อ.$district' : ''}'.trim(),
    ];
    return parts.join(' · ');
  }

  String get matchBadgeLabel => switch (matchKind) {
        DispatchCoordMatchKind.existingPin => '🎯 พิกัดเดิมในเครื่อง',
        DispatchCoordMatchKind.government => '🏛️ หน่วยงาน/สถานที่',
        DispatchCoordMatchKind.village => '📍 พิกัดหมู่บ้าน',
        DispatchCoordMatchKind.subdistrict => '🗺️ ระดับตำบล',
        DispatchCoordMatchKind.none => '⚠️ ไม่มีพิกัด',
      };

  String buildNote() {
    final parts = <String>[
      if (docType.isNotEmpty) docType,
      if (redCaseNo.isNotEmpty) 'แดง: $redCaseNo',
      if (dueDate.isNotEmpty) 'นัด/ครบกำหนด: $dueDate',
      if (rawResult.isNotEmpty) 'ผลเดิม: $rawResult',
      if (matchedLabel.isNotEmpty && matchKind != DispatchCoordMatchKind.existingPin)
        'จับพิกัด: $matchedLabel',
    ];
    return parts.join(' | ');
  }
}

class CourtDispatchParseResult {
  const CourtDispatchParseResult({
    required this.entries,
    required this.sheetCount,
    required this.isCourtDispatchFormat,
  });

  final List<CourtDispatchEntry> entries;
  final int sheetCount;
  final bool isCourtDispatchFormat;

  int get matchedCount => entries.where((e) => e.hasCoords).length;
  int get unmatchedCount => entries.length - matchedCount;
}

/// Offline parser & 4-level geocoder for Thai Court Dispatch Registers
/// ("บัญชีจ่ายหมาย พนักงานศาลนี้ส่ง" in `.xlsx` or `.csv` format).
///
/// Uses the bundled `archive` + `xml` packages so `.xlsx` files are parsed
/// completely offline with zero extra dependencies.
class CourtDispatchImportService {
  const CourtDispatchImportService(this._db);

  final AppDatabase _db;
  static const _uuid = Uuid();

  /// Parses an `.xlsx` file from raw bytes and geocodes all dispatch rows offline.
  Future<CourtDispatchParseResult> parseXlsxBytes(
    Uint8List bytes, {
    String fallbackOfficer = '',
  }) async {
    final sheets = readXlsxSheets(bytes);
    return _parseSheetMap(sheets, fallbackOfficer: fallbackOfficer);
  }

  /// Parses a `.csv` string (supports multi-line quoted cells & UTF-8 BOM)
  /// and detects whether it is a Thai Court Dispatch Register.
  Future<CourtDispatchParseResult> parseCsvString(
    String rawText, {
    String fallbackOfficer = '',
  }) async {
    final cleaned = rawText.startsWith('\uFEFF') ? rawText.substring(1) : rawText;
    final rows = parseRfc4180Csv(cleaned);
    return _parseSheetMap({'CSV': rows}, fallbackOfficer: fallbackOfficer);
  }

  /// Pure-Dart `.xlsx` reader returning `sheetName -> List<List<String>>`.
  static Map<String, List<List<String>>> readXlsxSheets(Uint8List bytes) {
    final archive = ZipDecoder().decodeBytes(bytes);
    final fileMap = <String, ArchiveFile>{};
    for (final f in archive) {
      if (f.isFile) {
        fileMap[f.name.replaceAll('\\', '/')] = f;
      }
    }

    // 1. Parse sharedStrings.xml (if present)
    final sharedStrings = <String>[];
    final sstFile = fileMap['xl/sharedStrings.xml'];
    if (sstFile != null) {
      final sstXml = XmlDocument.parse(utf8.decode(sstFile.content as List<int>, allowMalformed: true));
      for (final si in sstXml.findAllElements('si')) {
        final buf = StringBuffer();
        for (final t in si.findAllElements('t')) {
          buf.write(t.innerText);
        }
        sharedStrings.add(buf.toString());
      }
    }

    // 2. Map sheet names to target XML paths via workbook.xml + workbook.xml.rels
    final relTargets = <String, String>{};
    final relsFile = fileMap['xl/_rels/workbook.xml.rels'];
    if (relsFile != null) {
      final relsXml = XmlDocument.parse(utf8.decode(relsFile.content as List<int>, allowMalformed: true));
      for (final rel in relsXml.findAllElements('Relationship')) {
        final id = rel.getAttribute('Id');
        final target = rel.getAttribute('Target');
        if (id != null && target != null) {
          final normalized = target.startsWith('/')
              ? target.substring(1)
              : target.startsWith('xl/')
                  ? target
                  : 'xl/$target';
          relTargets[id] = normalized;
        }
      }
    }

    final sheetOrder = <(String name, String path)>[];
    final wbFile = fileMap['xl/workbook.xml'];
    if (wbFile != null) {
      final wbXml = XmlDocument.parse(utf8.decode(wbFile.content as List<int>, allowMalformed: true));
      var idx = 1;
      for (final sheet in wbXml.findAllElements('sheet')) {
        final name = sheet.getAttribute('name') ?? 'Sheet$idx';
        final rId = sheet.getAttribute('r:id') ?? sheet.getAttribute('id');
        final path = (rId != null ? relTargets[rId] : null) ?? 'xl/worksheets/sheet$idx.xml';
        if (fileMap.containsKey(path)) {
          sheetOrder.add((name, path));
        }
        idx++;
      }
    }

    // Fallback: scan xl/worksheets/sheet*.xml if workbook.xml mapping was empty
    if (sheetOrder.isEmpty) {
      final wsKeys = fileMap.keys
          .where((k) => k.startsWith('xl/worksheets/sheet') && k.endsWith('.xml'))
          .toList()
        ..sort();
      for (final k in wsKeys) {
        sheetOrder.add((k.split('/').last.replaceAll('.xml', ''), k));
      }
    }

    // 3. Parse each worksheet XML into dense rows
    final result = <String, List<List<String>>>{};
    for (final (sheetName, path) in sheetOrder) {
      final wsFile = fileMap[path];
      if (wsFile == null) continue;
      final wsXml = XmlDocument.parse(utf8.decode(wsFile.content as List<int>, allowMalformed: true));
      final rows = <List<String>>[];
      for (final rowEl in wsXml.findAllElements('row')) {
        final cellValues = <int, String>{};
        var maxCol = -1;
        var sequentialCol = 0;

        for (final c in rowEl.findElements('c')) {
          final ref = c.getAttribute('r');
          final colIdx = ref != null ? _excelColIndexFromRef(ref) : sequentialCol;
          sequentialCol = colIdx + 1;
          if (colIdx > maxCol) maxCol = colIdx;

          final cellType = c.getAttribute('t');
          String val = '';
          if (cellType == 's') {
            final vText = c.getElement('v')?.innerText.trim() ?? '';
            final sIdx = int.tryParse(vText);
            if (sIdx != null && sIdx >= 0 && sIdx < sharedStrings.length) {
              val = sharedStrings[sIdx];
            }
          } else if (cellType == 'inlineStr') {
            final buf = StringBuffer();
            for (final t in c.findAllElements('t')) {
              buf.write(t.innerText);
            }
            val = buf.toString();
          } else {
            val = c.getElement('v')?.innerText ?? '';
          }
          cellValues[colIdx] = val;
        }

        if (maxCol >= 0) {
          final dense = List<String>.generate(maxCol + 1, (i) => cellValues[i] ?? '');
          rows.add(dense);
        }
      }
      result[sheetName] = rows;
    }

    return result;
  }

  static int _excelColIndexFromRef(String ref) {
    var col = 0;
    for (var i = 0; i < ref.length; i++) {
      final code = ref.codeUnitAt(i);
      if (code >= 65 && code <= 90) {
        col = col * 26 + (code - 64);
      } else if (code >= 97 && code <= 122) {
        col = col * 26 + (code - 96);
      } else {
        break;
      }
    }
    return col > 0 ? col - 1 : 0;
  }

  /// RFC 4180 CSV parser supporting multi-line quoted fields.
  static List<List<String>> parseRfc4180Csv(String input) {
    final rows = <List<String>>[];
    var row = <String>[];
    final cell = StringBuffer();
    var inQuotes = false;

    for (var i = 0; i < input.length; i++) {
      final ch = input[i];
      if (inQuotes) {
        if (ch == '"') {
          if (i + 1 < input.length && input[i + 1] == '"') {
            cell.write('"');
            i++;
          } else {
            inQuotes = false;
          }
        } else {
          cell.write(ch);
        }
      } else {
        if (ch == '"') {
          inQuotes = true;
        } else if (ch == ',') {
          row.add(cell.toString());
          cell.clear();
        } else if (ch == '\n' || ch == '\r') {
          if (ch == '\r' && i + 1 < input.length && input[i + 1] == '\n') {
            i++;
          }
          row.add(cell.toString());
          cell.clear();
          if (row.any((c) => c.trim().isNotEmpty)) {
            rows.add(row);
          }
          row = <String>[];
        } else {
          cell.write(ch);
        }
      }
    }
    if (cell.isNotEmpty || row.isNotEmpty) {
      row.add(cell.toString());
      if (row.any((c) => c.trim().isNotEmpty)) {
        rows.add(row);
      }
    }
    return rows;
  }

  Future<CourtDispatchParseResult> _parseSheetMap(
    Map<String, List<List<String>>> sheets, {
    String fallbackOfficer = '',
  }) async {
    final activePins = await _db.getAllActivePins();
    final landmarks = await _db.select(_db.placeLandmarks).get();

    final entries = <CourtDispatchEntry>[];
    var detectedCourtFormat = false;

    for (final entry in sheets.entries) {
      final sheetName = entry.key;
      final rows = entry.value;
      Map<String, int>? colMap;

      for (final row in rows) {
        final normCells = row.map((c) => _cleanCell(c).replaceAll(RegExp(r'\s+'), '')).toList();
        final idxBlack = normCells.indexWhere((c) => c.contains('เลขดำ'));
        final idxAddr = normCells.indexWhere((c) => c == 'ที่อยู่');
        if (idxBlack != -1 && idxAddr != -1) {
          detectedCourtFormat = true;
          colMap = {
            'seq': normCells.indexWhere((c) => c == 'ที่'),
            'black': idxBlack,
            'red': normCells.indexWhere((c) => c.contains('เลขแดง')),
            'plaintiff': normCells.indexWhere((c) => c == 'โจทก์'),
            'defendant': normCells.indexWhere((c) => c == 'จำเลย'),
            'docType': normCells.indexWhere((c) => c.contains('หมายอะไร')),
            'toWhom': normCells.indexWhere((c) => c.contains('หมายถึงใคร')),
            'addr': idxAddr,
            'subdistrict': normCells.indexWhere((c) => c == 'ตำบล'),
            'district': normCells.indexWhere((c) => c == 'อำเภอ'),
            'officer': normCells.indexWhere((c) => c.contains('ผู้ส่งหมาย') || c.contains('เจ้าของหมาย')),
            'result': normCells.indexWhere((c) => c.contains('ผลการส่ง')),
            'dueDate': normCells.indexWhere(
              (c) => c.contains('วันนัด') || c.contains('ครบกำหนด') || c.contains('กำหนดส่ง'),
            ),
          };
          continue;
        }

        if (colMap == null) continue;

        String cellAt(String key) {
          final i = colMap![key] ?? -1;
          if (i < 0 || i >= row.length) return '';
          return _cleanCell(row[i]);
        }

        final seqVal = cellAt('seq');
        final blackNo = _cleanCaseNo(cellAt('black'));
        if (blackNo.isEmpty) continue;
        if (seqVal.isNotEmpty && double.tryParse(seqVal) == null) continue;

        final redNo = _cleanCaseNo(cellAt('red'));
        final docType = cellAt('docType').isEmpty ? 'หมายเรียกและสำเนาคำฟ้อง' : cellAt('docType');
        final defendant = cellAt('defendant');
        final toWhom = cellAt('toWhom');
        final party = resolvePartyRoleAndName(toWhom, defendant);

        final addr = parseCourtAddress(cellAt('addr'));
        final subdistrict = _stripSubPrefix(cellAt('subdistrict'));
        final district = _stripDistPrefix(cellAt('district'));
        final officer = cellAt('officer').isNotEmpty ? cellAt('officer') : fallbackOfficer;
        final rawResult = cellAt('result');
        final dueDate = cellAt('dueDate');

        final geo = _matchOfflineCoords(
          activePins: activePins,
          landmarks: landmarks,
          blackCaseNo: blackNo,
          recipientName: party.recipientName,
          houseNo: addr.houseNo,
          moo: addr.moo,
          subdistrict: subdistrict,
          district: district,
        );

        entries.add(
          CourtDispatchEntry(
            id: _uuid.v4(),
            sourceSheet: sheetName,
            blackCaseNo: blackNo,
            redCaseNo: redNo,
            docType: docType,
            recipientName: party.recipientName,
            recipientRole: party.recipientRole,
            houseNo: addr.houseNo,
            moo: addr.moo,
            soi: addr.soi,
            road: addr.road,
            subdistrict: subdistrict,
            district: district,
            officerName: officer,
            rawResult: rawResult,
            dueDate: dueDate,
            lat: geo.lat,
            lng: geo.lng,
            matchedLabel: geo.label,
            matchKind: geo.kind,
            existingPinId: geo.existingPinId,
            existingVisitStatus: geo.existingVisitStatus,
            isDuplicate: geo.isDuplicate,
          ),
        );
      }
    }

    return CourtDispatchParseResult(
      entries: entries,
      sheetCount: sheets.length,
      isCourtDispatchFormat: detectedCourtFormat,
    );
  }

  /// Parses `"157/114 ม. 3 ซ. - ถ. มิตรภาพ"` into houseNo, moo, soi, road.
  static ({String houseNo, String moo, String soi, String road}) parseCourtAddress(String rawAddr) {
    final text = _cleanCell(rawAddr);
    if (text.isEmpty) {
      return (houseNo: '', moo: '', soi: '', road: '');
    }

    String cleanDash(String v) {
      final t = v.trim();
      return (t.isEmpty || t == '-') ? '' : t;
    }

    final fullMatch = RegExp(r'^(.*?)\s*ม\.\s*(.*?)\s*ซ\.\s*(.*?)\s*ถ\.\s*(.*)$').firstMatch(text);
    if (fullMatch != null) {
      return (
        houseNo: cleanDash(fullMatch.group(1) ?? ''),
        moo: cleanDash(fullMatch.group(2) ?? ''),
        soi: cleanDash(fullMatch.group(3) ?? ''),
        road: cleanDash(fullMatch.group(4) ?? ''),
      );
    }

    final prefill = parseThaiAddressPrefill(text, '');
    return (
      houseNo: cleanDash(prefill.houseNo.isNotEmpty ? prefill.houseNo : text),
      moo: cleanDash(prefill.moo),
      soi: cleanDash(prefill.soi),
      road: cleanDash(prefill.road),
    );
  }

  /// Resolves recipient name and legal role from `"หมายถึงใคร"` and `"จำเลย"`.
  static ({String recipientRole, String recipientName}) resolvePartyRoleAndName(
    String toWhomRaw,
    String defendantRaw,
  ) {
    final toWhom = _cleanCell(toWhomRaw).replaceAll(RegExp(r'\s+'), ' ');
    final defendant = _cleanCell(defendantRaw).replaceAll(RegExp(r'\s+'), ' ');

    if (toWhom.isEmpty) {
      return (recipientRole: 'จำเลย', recipientName: defendant.isEmpty ? '-' : defendant);
    }

    if (RegExp(r'^(จำเลย|จำเลยที่\s*[\d,\-\s]+|ผู้เสียหายที่\s*[\d,\-\s]+|คู่กรณีอีกฝ่าย|ภูมิลำเนาผู้ตาย)$')
        .hasMatch(toWhom)) {
      return (
        recipientRole: toWhom,
        recipientName: defendant.isNotEmpty ? defendant : toWhom,
      );
    }

    final roleSuffix = RegExp(r'(จำเลยที่\s*\d+|ที่\s*\d+|โจทก์|ผู้เสียหาย|ทายาท)$').firstMatch(toWhom);
    if (roleSuffix != null) {
      final rawRole = roleSuffix.group(1)!;
      final role = rawRole.startsWith('ที่') ? 'จำเลย$rawRole' : rawRole;
      final nameOnly = toWhom.substring(0, roleSuffix.start).trim();
      return (
        recipientRole: role,
        recipientName: nameOnly.isNotEmpty ? nameOnly : toWhom,
      );
    }

    return (recipientRole: 'จำเลย', recipientName: toWhom);
  }

  ({
    double? lat,
    double? lng,
    String label,
    DispatchCoordMatchKind kind,
    String? existingPinId,
    String? existingVisitStatus,
    bool isDuplicate,
  }) _matchOfflineCoords({
    required List<HousePin> activePins,
    required List<PlaceLandmark> landmarks,
    required String blackCaseNo,
    required String recipientName,
    required String houseNo,
    required String moo,
    required String subdistrict,
    required String district,
  }) {
    final cBlack = _norm(blackCaseNo);
    final cParty = _norm(recipientName);
    final cHouse = _norm(houseNo);
    final cMoo = _normMoo(moo);
    final cSub = _norm(_stripSubPrefix(subdistrict));
    final cDist = _norm(_stripDistPrefix(district));

    // Level 1A: Exact houseNo + subdistrict + district (+ moo) in existing house_pins
    if (cHouse.isNotEmpty && cHouse != '-' && cSub.isNotEmpty && cDist.isNotEmpty) {
      for (final p in activePins) {
        if (_norm(p.houseNo) != cHouse) continue;
        if (_norm(_stripSubPrefix(p.subdistrict)) != cSub) continue;
        if (_norm(_stripDistPrefix(p.district)) != cDist) continue;
        final pMoo = _normMoo(p.moo);
        if (cMoo.isNotEmpty && pMoo.isNotEmpty && cMoo != pMoo) continue;
        final sameCase = cBlack.isNotEmpty && _norm(p.refCode ?? '') == cBlack;
        return (
          lat: p.lat,
          lng: p.lng,
          label: 'บ้านเลขที่ ${p.houseNo}',
          kind: DispatchCoordMatchKind.existingPin,
          existingPinId: p.id,
          existingVisitStatus: p.visitStatus,
          isDuplicate: sameCase,
        );
      }
    }

    // Level 1B: Same recipientName + subdistrict + district in existing house_pins
    if (cParty.length >= 4 && cSub.isNotEmpty && cDist.isNotEmpty) {
      for (final p in activePins) {
        if (_norm(_stripSubPrefix(p.subdistrict)) != cSub) continue;
        if (_norm(_stripDistPrefix(p.district)) != cDist) continue;
        final pRec = _norm(p.recipientName);
        if (pRec.length >= 4 && (pRec == cParty || pRec.contains(cParty) || cParty.contains(pRec))) {
          final sameCase = cBlack.isNotEmpty && _norm(p.refCode ?? '') == cBlack;
          return (
            lat: p.lat,
            lng: p.lng,
            label: p.recipientName,
            kind: DispatchCoordMatchKind.existingPin,
            existingPinId: p.id,
            existingVisitStatus: p.visitStatus,
            isDuplicate: sameCase,
          );
        }
      }
    }

    // Level 2: Named government office / court / prison in houseNo (non-numeric)
    if (houseNo.isNotEmpty && !RegExp(r'^\d').hasMatch(houseNo)) {
      final normGov = _norm(houseNo.replaceAll('สนง.', 'สำนักงาน'));
      if (normGov.length >= 4) {
        for (final lm in landmarks) {
          if (lm.placeType == 'village' || lm.placeType == 'moo_village' || lm.placeType == 'hamlet') {
            continue;
          }
          final nLm = _norm(lm.name);
          if (nLm.contains(normGov) || normGov.contains(nLm)) {
            return (
              lat: lm.lat,
              lng: lm.lng,
              label: lm.name,
              kind: DispatchCoordMatchKind.government,
              existingPinId: null,
              existingVisitStatus: null,
              isDuplicate: false,
            );
          }
        }
      }
    }

    // Level 3: Exact village match (district + subdistrict + moo) in place_landmarks
    if (cDist.isNotEmpty && cSub.isNotEmpty && cMoo.isNotEmpty) {
      final mooPattern = RegExp('(หมู่ที่|หมู่|ม\\.)\\s*$cMoo(\\D|\$)');
      for (final lm in landmarks) {
        final nName = _norm(lm.name);
        if (!nName.contains(cSub)) continue;
        if (!nName.contains(cDist) && !_norm(lm.nameEn).contains(cDist)) continue;
        if (mooPattern.hasMatch(lm.name)) {
          return (
            lat: lm.lat,
            lng: lm.lng,
            label: lm.name,
            kind: DispatchCoordMatchKind.village,
            existingPinId: null,
            existingVisitStatus: null,
            isDuplicate: false,
          );
        }
      }
    }

    // Level 4: Subdistrict fallback (district + subdistrict)
    if (cDist.isNotEmpty && cSub.isNotEmpty) {
      for (final lm in landmarks) {
        final nName = _norm(lm.name);
        if (nName.contains(cSub) && nName.contains(cDist)) {
          return (
            lat: lm.lat,
            lng: lm.lng,
            label: 'ต.$subdistrict อ.$district',
            kind: DispatchCoordMatchKind.subdistrict,
            existingPinId: null,
            existingVisitStatus: null,
            isDuplicate: false,
          );
        }
      }
    }

    return (
      lat: null,
      lng: null,
      label: '',
      kind: DispatchCoordMatchKind.none,
      existingPinId: null,
      existingVisitStatus: null,
      isDuplicate: false,
    );
  }

  /// Saves selected dispatch entries into `house_pins` (if [saveAsPins] is true)
  /// and builds an optimized `List<MissionStop>` ready for the Mission Queue.
  Future<({List<MissionStop> stops, int savedPinsCount})> buildMissionFromEntries({
    required List<CourtDispatchEntry> entries,
    required bool saveAsPins,
    required bool optimizeNearest,
    double? originLat,
    double? originLng,
  }) async {
    final valid = entries.where((e) => e.hasCoords).toList();
    final now = DateTime.now().toUtc();
    var savedCount = 0;
    final stops = <MissionStop>[];

    for (final e in valid) {
      String? pinId = e.existingPinId;
      if (saveAsPins && pinId == null) {
        pinId = _uuid.v4();
        final roadOrSoi = combineRoadAndSoi(e.soi, e.road);
        await _db.into(_db.housePins).insert(
              HousePinsCompanion.insert(
                id: pinId,
                houseNo: e.houseNo.isNotEmpty ? e.houseNo : e.blackCaseNo,
                moo: Value(e.moo),
                roadOrSoi: Value(roadOrSoi),
                subdistrict: Value(e.subdistrict),
                district: Value(e.district),
                lat: e.lat!,
                lng: e.lng!,
                refCode: Value(e.blackCaseNo),
                assignee: Value(e.officerName),
                recipientName: Value(e.recipientName),
                recipientRole: Value(e.recipientRole),
                note: Value(e.buildNote()),
                visitStatus: const Value('PENDING_VISIT'),
                syncStatus: const Value('PENDING'),
                updatedAt: now,
              ),
            );
        savedCount++;
      }

      final stopLabel = [
        e.displayTitle,
        if (e.subdistrict.isNotEmpty) 'ต.${e.subdistrict}',
      ].join(' ');

      stops.add(
        MissionStop(
          id: pinId != null ? 'pin_$pinId' : e.id,
          kind: pinId != null ? MissionStopKind.housePin : MissionStopKind.waypoint,
          label: stopLabel,
          subtitle: '${e.blackCaseNo}${e.docType.isNotEmpty ? ' · ${e.docType}' : ''}',
          lat: e.lat!,
          lng: e.lng!,
          pinId: pinId,
          houseNo: e.houseNo,
          moo: e.moo,
          subdistrict: e.subdistrict,
          category: pinId != null ? 'house' : 'dispatch',
          recipientName: e.recipientName,
          recipientRole: e.recipientRole,
          caseNo: e.blackCaseNo,
          docType: e.docType,
        ),
      );
    }

    if (optimizeNearest && stops.length > 1 && originLat != null && originLng != null) {
      final optimized = RouteService().optimizeMultiStop<MissionStop>(
        stops: stops,
        startLat: originLat,
        startLng: originLng,
        latOf: (s) => s.lat,
        lngOf: (s) => s.lng,
      );
      return (stops: optimized.ordered, savedPinsCount: savedCount);
    }

    return (stops: stops, savedPinsCount: savedCount);
  }

  static String _cleanCell(String val) => val.replaceAll('\r\n', '\n').trim();

  static String _cleanCaseNo(String val) {
    final s = _cleanCell(val);
    if (s.isEmpty) return '';
    return s.split('\n').map((p) => p.trim()).where((p) => p.isNotEmpty).join(' / ');
  }

  static String _norm(String val) => val.replaceAll(RegExp(r'\s+'), '').toLowerCase();

  static String _stripSubPrefix(String val) =>
      val.replaceFirst(RegExp(r'^(ตำบล|ต\.|แขวง)\s*'), '').trim();

  static String _stripDistPrefix(String val) =>
      val.replaceFirst(RegExp(r'^(อำเภอ|อ\.|เขต)\s*'), '').trim();

  static String _normMoo(String val) =>
      val.replaceFirst(RegExp(r'^(หมู่ที่|หมู่|ม\.)\s*'), '').replaceAll(RegExp(r'\s+'), '').trim();
}
