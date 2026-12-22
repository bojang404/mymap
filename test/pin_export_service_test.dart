import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:osm_pinmap_offline/core/db/app_database.dart';
import 'package:osm_pinmap_offline/core/io/pin_export_service.dart';

void main() {
  final samplePins = [
    HousePin(
      id: 'p1',
      houseNo: '100',
      moo: '1',
      roadOrSoi: 'ซอย 5 ถนน มิตรภาพ',
      subdistrict: 'เมืองพล',
      district: 'พล',
      province: 'ขอนแก่น',
      zoneCode: 'Z01',
      refCode: 'REF-1',
      lat: 15.8167,
      lng: 102.5989,
      visitStatus: 'VISITED',
      note: 'บ้านสีขาว',
      assignee: '',
      recipientName: 'นายสมชาย',
      recipientRole: 'เจ้าบ้าน',
      version: 1,
      syncStatus: 'SYNCED',
      updatedAt: DateTime.utc(2026, 12, 21, 10, 0),
    ),
    HousePin(
      id: 'p2',
      houseNo: '103',
      moo: '2',
      roadOrSoi: '',
      subdistrict: 'บ้านไผ่',
      district: 'บ้านไผ่',
      province: 'ขอนแก่น',
      zoneCode: 'Z05',
      lat: 16.0600,
      lng: 102.7300,
      visitStatus: 'PENDING_VISIT',
      note: '',
      assignee: '',
      recipientName: '',
      recipientRole: '',
      version: 1,
      syncStatus: 'PENDING',
      updatedAt: DateTime.utc(2026, 12, 21, 11, 0),
    ),
  ];

  test('filterPins filters by status, district, subdistrict, and zone', () {
    expect(PinExportService.filterPins(samplePins, visitStatus: 'VISITED').length, 1);
    expect(PinExportService.filterPins(samplePins, district: 'บ้านไผ่').single.id, 'p2');
    expect(PinExportService.filterPins(samplePins, subdistrict: 'เมืองพล').single.id, 'p1');
    expect(PinExportService.filterPins(samplePins, subdistrict: 'บ้านไผ่').single.id, 'p2');
    expect(
      PinExportService.filterPins(samplePins, district: 'พล', subdistrict: 'บ้านไผ่'),
      isEmpty,
    );
    expect(PinExportService.filterPins(samplePins, zoneCode: 'Z01').single.id, 'p1');
  });

  test('buildKml includes status styles and full ExtendedData', () {
    final kml = PinExportService.buildKml(samplePins);
    expect(kml, contains('<Style id="visited">'));
    expect(kml, contains('<Style id="pending">'));
    expect(kml, contains('<styleUrl>#visited</styleUrl>'));
    expect(kml, contains('<styleUrl>#pending</styleUrl>'));
    expect(kml, contains('<Data name="subdistrict"><value>เมืองพล</value></Data>'));
    expect(kml, contains('<Data name="zone_code"><value>Z01</value></Data>'));
  });

  test('buildCsvBytes writes UTF-8 BOM, split soi/road, and Google Maps link', () {
    final bytes = PinExportService.buildCsvBytes(samplePins);
    expect(bytes.sublist(0, 3), [0xEF, 0xBB, 0xBF]);
    final text = utf8.decode(bytes.sublist(3));
    expect(text, contains('google_maps_url'));
    expect(text, contains('https://www.google.com/maps/search/?api=1&query=15.816700,102.598900'));
    expect(text, contains('"5","มิตรภาพ"'));
  });

  test('buildGeoJson outputs valid FeatureCollection with properties', () {
    final raw = PinExportService.buildGeoJson(samplePins);
    final decoded = jsonDecode(raw) as Map<String, dynamic>;
    expect(decoded['type'], 'FeatureCollection');
    final features = decoded['features'] as List;
    expect(features.length, 2);
    final props = (features.first as Map)['properties'] as Map;
    expect(props['house_no'], '100');
    expect(props['google_maps_url'], contains('15.816700,102.598900'));
  });
}
