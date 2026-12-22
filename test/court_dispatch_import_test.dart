import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:osm_pinmap_offline/core/db/app_database.dart';
import 'package:osm_pinmap_offline/core/io/court_dispatch_import_service.dart';
import 'package:osm_pinmap_offline/core/io/google_maps_io_service.dart';

Uint8List _buildSampleDispatchXlsx() {
  final sharedStrings = <String>[
    'บัญชีจ่ายหมาย พนักงานศาลนี้ส่ง', // 0
    'ที่', // 1
    'เลขดำที่', // 2
    'เลขแดงที่', // 3
    'โจทก์', // 4
    'จำเลย', // 5
    'หมายอะไร', // 6
    'หมายถึงใคร', // 7
    'ที่อยู่', // 8
    'ตำบล', // 9
    'อำเภอ', // 10
    'ผู้ส่งหมาย', // 11
    'ผลการส่ง', // 12
    'ผบE123/2569', // 13
    'ธนาคาร ก', // 14
    'นายสมชาย ใจดี', // 15
    'หมายเรียกและสำเนาคำฟ้อง', // 16
    'จำเลยที่ 1', // 17
    '157/114 ม. 3 ซ. วัดศรี ถ. มิตรภาพ', // 18
    'เมืองพล', // 19
    'พล', // 20
    'จนท.กิตติ', // 21
    'อ456/2569', // 22
    'อัยการ', // 23
    'นางสาวมาลี สุขใจ', // 24
    'หมายนัดสืบพยาน', // 25
    'นางสาวมาลี สุขใจ จำเลยที่ 2', // 26
    '99 ม. 2 ซ. - ถ. -', // 27
    'โสกนกเต็น', // 28
  ];

  final sstBuf = StringBuffer()
    ..write('<?xml version="1.0" encoding="UTF-8"?>')
    ..write('<sst xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">');
  for (final s in sharedStrings) {
    sstBuf.write('<si><t>$s</t></si>');
  }
  sstBuf.write('</sst>');

  const workbookXml = '''<?xml version="1.0" encoding="UTF-8"?>
<workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">
  <sheets>
    <sheet name="หมายฟรี" sheetId="1" r:id="rId1"/>
  </sheets>
</workbook>''';

  const relsXml = '''<?xml version="1.0" encoding="UTF-8"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
  <Relationship Id="rId1" Target="worksheets/sheet1.xml"/>
</Relationships>''';

  const sheetXml = '''<?xml version="1.0" encoding="UTF-8"?>
<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">
  <sheetData>
    <row r="1"><c r="A1" t="s"><v>0</v></c></row>
    <row r="2">
      <c r="A2" t="s"><v>1</v></c>
      <c r="B2" t="s"><v>2</v></c>
      <c r="C2" t="s"><v>3</v></c>
      <c r="D2" t="s"><v>4</v></c>
      <c r="E2" t="s"><v>5</v></c>
      <c r="F2" t="s"><v>6</v></c>
      <c r="G2" t="s"><v>7</v></c>
      <c r="H2" t="s"><v>8</v></c>
      <c r="I2" t="s"><v>9</v></c>
      <c r="J2" t="s"><v>10</v></c>
      <c r="K2" t="s"><v>11</v></c>
      <c r="L2" t="s"><v>12</v></c>
    </row>
    <row r="3">
      <c r="A3"><v>1</v></c>
      <c r="B3" t="s"><v>13</v></c>
      <c r="D3" t="s"><v>14</v></c>
      <c r="E3" t="s"><v>15</v></c>
      <c r="F3" t="s"><v>16</v></c>
      <c r="G3" t="s"><v>17</v></c>
      <c r="H3" t="s"><v>18</v></c>
      <c r="I3" t="s"><v>19</v></c>
      <c r="J3" t="s"><v>20</v></c>
      <c r="K3" t="s"><v>21</v></c>
    </row>
    <row r="4">
      <c r="A4"><v>2</v></c>
      <c r="B4" t="s"><v>22</v></c>
      <c r="D4" t="s"><v>23</v></c>
      <c r="E4" t="s"><v>24</v></c>
      <c r="F4" t="s"><v>25</v></c>
      <c r="G4" t="s"><v>26</v></c>
      <c r="H4" t="s"><v>27</v></c>
      <c r="I4" t="s"><v>28</v></c>
      <c r="J4" t="s"><v>20</v></c>
      <c r="K4" t="s"><v>21</v></c>
    </row>
  </sheetData>
</worksheet>''';

  final archive = Archive();
  void addStr(String name, String content) {
    final data = utf8.encode(content);
    archive.addFile(ArchiveFile(name, data.length, data));
  }

  addStr('xl/sharedStrings.xml', sstBuf.toString());
  addStr('xl/workbook.xml', workbookXml);
  addStr('xl/_rels/workbook.xml.rels', relsXml);
  addStr('xl/worksheets/sheet1.xml', sheetXml);

  return Uint8List.fromList(ZipEncoder().encode(archive));
}

void main() {
  late AppDatabase db;

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    await db.into(db.housePins).insert(
          HousePinsCompanion.insert(
            id: 'existing-house-1',
            houseNo: '157/114',
            moo: const Value('3'),
            subdistrict: const Value('เมืองพล'),
            district: const Value('พล'),
            lat: 15.8155,
            lng: 102.5988,
            updatedAt: DateTime.now().toUtc(),
          ),
        );
    await db.seedLandmarksBatch([
      PlaceLandmarksCompanion.insert(
        id: 'vil-sok-2',
        name: 'บ้านโสกนกเต็น หมู่ 2 ต.โสกนกเต็น อ.พล',
        placeType: const Value('village'),
        lat: 15.7921,
        lng: 102.5712,
      ),
    ]);
  });

  tearDown(() async {
    await db.close();
  });

  test('parses Court Dispatch .xlsx offline, geocodes 4-level, and builds mission stops', () async {
    final svc = CourtDispatchImportService(db);
    final bytes = _buildSampleDispatchXlsx();

    final parsed = await svc.parseXlsxBytes(bytes);
    expect(parsed.isCourtDispatchFormat, isTrue);
    expect(parsed.sheetCount, 1);
    expect(parsed.entries.length, 2);

    // Row 1: matches existing house pin in DB
    final e1 = parsed.entries[0];
    expect(e1.blackCaseNo, 'ผบE123/2569');
    expect(e1.recipientName, 'นายสมชาย ใจดี');
    expect(e1.recipientRole, 'จำเลยที่ 1');
    expect(e1.houseNo, '157/114');
    expect(e1.moo, '3');
    expect(e1.soi, 'วัดศรี');
    expect(e1.road, 'มิตรภาพ');
    expect(e1.matchKind, DispatchCoordMatchKind.existingPin);
    expect(e1.existingPinId, 'existing-house-1');
    expect(e1.lat, closeTo(15.8155, 0.0001));

    // Row 2: matches DOPA village landmark offline
    final e2 = parsed.entries[1];
    expect(e2.blackCaseNo, 'อ456/2569');
    expect(e2.recipientName, 'นางสาวมาลี สุขใจ');
    expect(e2.recipientRole, 'จำเลยที่ 2');
    expect(e2.houseNo, '99');
    expect(e2.moo, '2');
    expect(e2.matchKind, DispatchCoordMatchKind.village);
    expect(e2.lat, closeTo(15.7921, 0.0001));

    // Convert into Mission Queue + save new pin to DB
    final mission = await svc.buildMissionFromEntries(
      entries: parsed.entries,
      saveAsPins: true,
      optimizeNearest: true,
      originLat: 15.7900,
      originLng: 102.5700,
    );
    expect(mission.stops.length, 2);
    expect(mission.savedPinsCount, 1); // e1 already existed; e2 inserted as new pin
    // Nearest-neighbor from (15.79, 102.57) puts e2 first
    expect(mission.stops.first.label, contains('99'));

    final allPins = await db.getAllActivePins();
    expect(allPins.length, 2);
    final inserted = allPins.firstWhere((p) => p.houseNo == '99');
    expect(inserted.recipientName, 'นางสาวมาลี สุขใจ');
    expect(inserted.recipientRole, 'จำเลยที่ 2');
    expect(inserted.refCode, 'อ456/2569');
  });

  test('buildMultiStopShareText splits >10 stops into chained Google Maps chunks', () {
    final mapsIo = GoogleMapsIoService();
    final stops = List.generate(
      14,
      (i) => (label: 'บ้านเลขที่ ${i + 1}', lat: 15.80 + i * 0.01, lng: 102.60 + i * 0.01),
    );
    final text = mapsIo.buildMultiStopShareText(
      stops: stops,
      originLat: 15.79,
      originLng: 102.59,
    );
    expect(text, contains('ชุดที่ 1/2 (จุด 1–10)'));
    expect(text, contains('ชุดที่ 2/2 (จุด 11–14)'));
    expect(RegExp(r'https://www\.google\.com/maps/dir/').allMatches(text).length, 2);
    // Chunk 2 origin should chain from stop #10 (index 9 => 15.89, 102.69)
    expect(text, contains('origin=15.890000%2C102.690000'));
  });
}
