import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:osm_pinmap_offline/core/db/app_database.dart';
import 'package:osm_pinmap_offline/core/io/google_maps_io_service.dart';
import 'package:osm_pinmap_offline/core/search/smart_search_helper.dart';

void main() {
  test('SmartSearchHelper parses direct coordinates and Google Maps links', () {
    final plain = SmartSearchHelper.parseDirectCoordinates('15.8167, 102.5989');
    expect(plain, isNotNull);
    expect(plain!.lat, closeTo(15.8167, 1e-6));
    expect(plain.lng, closeTo(102.5989, 1e-6));

    final spaced = SmartSearchHelper.parseDirectCoordinates('16.4321 102.8257');
    expect(spaced, isNotNull);
    expect(spaced!.lat, closeTo(16.4321, 1e-6));

    final gmaps = SmartSearchHelper.parseDirectCoordinates(
      'https://www.google.com/maps/search/?api=1&query=15.80757,102.60117',
    );
    expect(gmaps, isNotNull);
    expect(gmaps!.lat, closeTo(15.80757, 1e-6));
    expect(gmaps.lng, closeTo(102.60117, 1e-6));

    expect(SmartSearchHelper.parseDirectCoordinates('ศาลจังหวัดพล'), isNull);
  });

  test('SmartSearchHelper expands Thai abbreviations, brands, and moo numbers', () {
    final hosp = SmartSearchHelper.expandTokenGroups('รพ.พล');
    expect(hosp.first, contains('โรงพยาบาลพล'));

    final conv = SmartSearchHelper.expandTokenGroups('เซเว่น บ้านไผ่');
    expect(conv.length, 2);
    expect(conv[0], contains('7-eleven'));
    expect(conv[1], contains('บ้านไผ่'));

    final pin = SmartSearchHelper.expandTokenGroups('บ้านเลขที่ 123 หมู่ 4 ต.เมืองพล');
    expect(pin.length, 3);
    expect(pin[0], contains('123'));
    expect(pin[1], contains('ม.4'));
    expect(pin[2], contains('เมืองพล'));
  });

  test('AppDatabase smart multi-token & abbreviation search works offline', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);

    await db.seedLandmarksBatch([
      PlaceLandmarksCompanion.insert(
        id: 'l1',
        name: 'โรงพยาบาลพล',
        lat: 15.815,
        lng: 102.598,
      ),
      PlaceLandmarksCompanion.insert(
        id: 'l2',
        name: '7-Eleven สาขาบ้านไผ่',
        lat: 16.060,
        lng: 102.730,
      ),
    ]);

    await db.upsertPin(
      HousePinsCompanion.insert(
        id: 'hp1',
        houseNo: '123/4',
        moo: const Value('4'),
        subdistrict: const Value('เมืองพล'),
        district: const Value('พล'),
        lat: 15.816,
        lng: 102.599,
        updatedAt: DateTime.utc(2026, 1, 1),
      ),
    );

    final hospHits = await db.searchLandmarks('รพ.พล');
    expect(hospHits.map((e) => e.id), contains('l1'));

    final convHits = await db.searchLandmarks('เซเว่น บ้านไผ่');
    expect(convHits.map((e) => e.id), contains('l2'));

    final pinHits = await db.searchPins('123 หมู่ 4 เมืองพล');
    expect(pinHits.map((e) => e.id), contains('hp1'));
  });

  test('GoogleMapsIoService parses Street View URLs (@3a, viewpoint, cbll)', () {
    final mapsIo = GoogleMapsIoService();

    final svAt = mapsIo.parseCoordsFromUrl(
      'https://www.google.com/maps/@15.816712,102.598934,3a,75y,90h,90t/data=!3m6!1e1',
    );
    expect(svAt, isNotNull);
    expect(svAt!.$1, closeTo(15.816712, 1e-6));
    expect(svAt.$2, closeTo(102.598934, 1e-6));

    final svViewpoint = mapsIo.parseCoordsFromUrl(
      'https://www.google.com/maps/@?api=1&map_action=pano&viewpoint=16.43210,102.82570',
    );
    expect(svViewpoint, isNotNull);
    expect(svViewpoint!.$1, closeTo(16.43210, 1e-6));
    expect(svViewpoint.$2, closeTo(102.82570, 1e-6));

    final svCbll = mapsIo.parseCoordsFromUrl(
      'https://maps.google.com/maps?layer=c&cbll=16.0601,102.7302',
    );
    expect(svCbll, isNotNull);
    expect(svCbll!.$1, closeTo(16.0601, 1e-6));
    expect(svCbll.$2, closeTo(102.7302, 1e-6));
  });

  test('SmartSearchHelper parses voice navigation & nearest-category commands', () {
    final fuel = SmartSearchHelper.parseVoiceCommand('นำทางไป ปั๊มน้ำมัน ใกล้สุด');
    expect(fuel.isNav, isTrue);
    expect(fuel.category, 'fuel');
    expect(fuel.wantNearest, isTrue);

    final rest = SmartSearchHelper.parseVoiceCommand('พาไป ร้านอาหาร ใกล้ฉัน');
    expect(rest.isNav, isTrue);
    expect(rest.category, 'restaurant');
    expect(rest.wantNearest, isTrue);

    final court = SmartSearchHelper.parseVoiceCommand('นำทางไป ศาลจังหวัดพล');
    expect(court.isNav, isTrue);
    expect(court.query, 'ศาลจังหวัดพล');

    final browse = SmartSearchHelper.parseVoiceCommand('วัด ใกล้สุด');
    expect(browse.isNav, isFalse);
    expect(browse.category, 'temple');
    expect(browse.wantNearest, isTrue);

    expect(
      SmartSearchHelper.parseVoiceControlAction('หยุดนำทาง'),
      VoiceControlAction.stopNavigation,
    );
    expect(
      SmartSearchHelper.parseVoiceControlAction('ปิดเสียง'),
      VoiceControlAction.muteVoice,
    );
    expect(
      SmartSearchHelper.parseVoiceControlAction('โหมดกลางคืน'),
      VoiceControlAction.darkMode,
    );
    expect(
      SmartSearchHelper.parseVoiceControlAction('ปักหมุดตรงนี้'),
      VoiceControlAction.pinHere,
    );
  });
}
