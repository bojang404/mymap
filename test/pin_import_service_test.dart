import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:drift/drift.dart' hide isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:osm_pinmap_offline/core/db/app_database.dart';
import 'package:osm_pinmap_offline/core/io/pin_import_service.dart';

void main() {
  late AppDatabase db;
  late PinImportService importService;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    importService = PinImportService(db);
  });

  tearDown(() async {
    await db.close();
  });

  group('PinImportService parsers', () {
    test('parseCsvString handles UTF-8 BOM, quoted commas, and skips blank/invalid coords', () {
      const csv = '\uFEFFid,house_no,moo,subdistrict,district,zone_code,lat,lng,note\n'
          'p1,12/3,4,เมืองพล,พล,Z01,15.816500,102.601200,"ใกล้ตลาด, ซอย 2"\n'
          'p2,99,1,เมืองพล,พล,Z01,,,พิกัดว่าง\n'
          'p3,100,2,เมืองพล,พล,Z01,not-a-lat,102.60,พิกัดผิด\n'
          'p4,45/1,7,บ้านไผ่,บ้านไผ่,Z05,16.0591,102.7305,ปกติ\n';

      final result = importService.parseCsvString(csv);
      expect(result.pins.length, 2);
      expect(result.skipped, 2);
      expect(result.pins[0].id, 'p1');
      expect(result.pins[0].houseNo, '12/3');
      expect(result.pins[0].moo, '4');
      expect(result.pins[0].note, 'ใกล้ตลาด, ซอย 2');
      expect(result.pins[1].district, 'บ้านไผ่');
    });

    test('parseCsvString combines separate soi and road columns', () {
      const csv = 'id,house_no,moo,soi,road,subdistrict,district,lat,lng\n'
          'p1,12/3,4,5,มิตรภาพ,เมืองพล,พล,15.816500,102.601200\n'
          'p2,99,1,ประชาคมร่วมใจ 1,,เมืองพล,พล,15.817500,102.602200\n';
      final result = importService.parseCsvString(csv);
      expect(result.pins.length, 2);
      expect(result.pins[0].roadOrSoi, 'ซอย 5 ถนน มิตรภาพ');
      expect(result.pins[1].roadOrSoi, 'ซอย ประชาคมร่วมใจ 1');
    });

    test('parseKmlString extracts Thai house number, moo, ExtendedData, and skips bad placemarks', () {
      const kml = '''<?xml version="1.0" encoding="UTF-8"?>
<kml xmlns="http://www.opengis.net/kml/2.2">
  <Document>
    <Placemark>
      <name>บ้านเลขที่ 88/2 ม.5</name>
      <description>หน้าโรงเรียน</description>
      <ExtendedData>
        <Data name="zone_code"><value>Z03</value></Data>
        <Data name="district"><value>แวงน้อย</value></Data>
      </ExtendedData>
      <Point><coordinates>102.4123,15.8011,0</coordinates></Point>
    </Placemark>
    <Placemark>
      <name>บ้านไม่มีพิกัด</name>
      <Point><coordinates></coordinates></Point>
    </Placemark>
  </Document>
</kml>''';

      final result = importService.parseKmlString(kml);
      expect(result.pins.length, 1);
      expect(result.skipped, 1);
      expect(result.pins.first.houseNo, '88/2');
      expect(result.pins.first.moo, '5');
      expect(result.pins.first.zoneCode, 'Z03');
      expect(result.pins.first.district, 'แวงน้อย');
      expect(result.pins.first.lat, closeTo(15.8011, 1e-6));
      expect(result.pins.first.lng, closeTo(102.4123, 1e-6));
    });

    test('parseKmzBytes unpacks doc.kml from zip archive', () {
      const kml = '''<?xml version="1.0" encoding="UTF-8"?>
<kml xmlns="http://www.opengis.net/kml/2.2">
  <Document>
    <Placemark>
      <name>บ้านเลขที่ 7/1 ม.2</name>
      <Point><coordinates>102.6012,15.8165,0</coordinates></Point>
    </Placemark>
  </Document>
</kml>''';
      final archive = Archive()
        ..addFile(ArchiveFile('doc.kml', utf8.encode(kml).length, utf8.encode(kml)));
      final kmzBytes = ZipEncoder().encode(archive);

      final result = importService.parseKmzBytes(kmzBytes);
      expect(result.pins.length, 1);
      expect(result.pins.first.houseNo, '7/1');
      expect(result.pins.first.moo, '2');
    });
  });

  group('PinImportService deduplication & applyImport', () {
    test('detects ID, address, and nearby spatial duplicates and applies resolutions', () async {
      final now = DateTime.now().toUtc();
      await db.upsertPinsBatch([
        HousePinsCompanion.insert(
          id: 'existing-1',
          version: const Value(3),
          houseNo: '10/1',
          moo: const Value('1'),
          subdistrict: const Value('เมืองพล'),
          district: const Value('พล'),
          lat: 15.816500,
          lng: 102.601200,
          syncStatus: const Value('SYNCED'),
          updatedAt: now,
        ),
        HousePinsCompanion.insert(
          id: 'existing-2',
          version: const Value(1),
          houseNo: '20/2',
          moo: const Value('2'),
          subdistrict: const Value('เมืองพล'),
          district: const Value('พล'),
          lat: 15.820000,
          lng: 102.605000,
          syncStatus: const Value('SYNCED'),
          updatedAt: now,
        ),
      ]);

      final existing = await db.getAllActivePins();
      final incoming = <ImportedPin>[
        // Matches existing-1 by address
        const ImportedPin(
          houseNo: '10/1',
          moo: '1',
          subdistrict: 'เมืองพล',
          district: 'พล',
          lat: 15.816510,
          lng: 102.601210,
          note: 'อัปเดตหมายเหตุใหม่',
        ),
        // Matches existing-2 by proximity (~5m)
        const ImportedPin(
          houseNo: '20/2-alt',
          moo: '2',
          subdistrict: 'เมืองพล',
          district: 'พล',
          lat: 15.820030,
          lng: 102.605020,
        ),
        // Brand new distant pin
        const ImportedPin(
          houseNo: '30/3',
          moo: '3',
          subdistrict: 'โนนศิลา',
          district: 'โนนศิลา',
          lat: 15.970000,
          lng: 102.660000,
        ),
      ];

      final analysis = importService.deduplicate(
        fileName: 'batch.csv',
        incoming: incoming,
        existing: existing,
        skippedInvalidCoords: 1,
      );

      expect(analysis.newPins.length, 1);
      expect(analysis.duplicates.length, 2);
      expect(analysis.skippedInvalidCoords, 1);

      final applyRes = await importService.applyImport(analysis, {
        0: DuplicateResolution.overwrite, // overwrite existing-1
        1: DuplicateResolution.skip, // skip existing-2 duplicate
      });

      expect(applyRes.inserted, 1);
      expect(applyRes.overwritten, 1);
      expect(applyRes.skipped, 1);

      final updatedPin1 = await db.getPinById('existing-1');
      expect(updatedPin1, isNotNull);
      expect(updatedPin1!.note, 'อัปเดตหมายเหตุใหม่');
      expect(updatedPin1.version, 3); // preserves base version for optimistic sync
      expect(updatedPin1.syncStatus, 'PENDING');

      final allActive = await db.getAllActivePins();
      expect(allActive.length, 3);
    });

    test('enrichMissingAddresses auto-fills subdistrict and district offline for KML pins', () async {
      await db.seedLandmarksBatch([
        PlaceLandmarksCompanion.insert(
          id: 'v1',
          name: 'บ้านหนองผือ ม.1 ต.บ้านไผ่ อ.บ้านไผ่',
          placeType: const Value('moo_village'),
          soi: const Value('ซอย 5'),
          road: const Value('ถนนมิตรภาพ'),
          lat: 16.1003,
          lng: 102.7160,
        ),
      ]);

      const kml = '''
<?xml version="1.0" encoding="UTF-8"?>
<kml xmlns="http://www.opengis.net/kml/2.2">
  <Document>
    <Placemark>
      <name>100 หมู่ 1</name>
      <Point><coordinates>102.7161,16.1004,0</coordinates></Point>
    </Placemark>
    <Placemark>
      <name>103 ม.2</name>
      <Point><coordinates>102.7162,16.1005,0</coordinates></Point>
    </Placemark>
  </Document>
</kml>
''';
      final parsed = importService.parseKmlString(kml);
      final enriched = await importService.enrichMissingAddresses(parsed.pins);
      expect(enriched.length, 2);
      expect(enriched[0].houseNo, '100');
      expect(enriched[0].moo, '1');
      expect(enriched[0].subdistrict, 'บ้านไผ่');
      expect(enriched[0].district, 'บ้านไผ่');
      expect(enriched[0].roadOrSoi, 'ซอย 5 ถนน มิตรภาพ');
      expect(enriched[1].houseNo, '103');
      expect(enriched[1].moo, '2');
      expect(enriched[1].subdistrict, 'บ้านไผ่');
      expect(enriched[1].district, 'บ้านไผ่');
      expect(enriched[1].roadOrSoi, 'ซอย 5 ถนน มิตรภาพ');
    });
  });
}
