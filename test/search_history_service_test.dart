import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:osm_pinmap_offline/core/db/app_database.dart';
import 'package:osm_pinmap_offline/core/search/search_history_service.dart';

void main() {
  late AppDatabase db;
  late SearchHistoryService history;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    history = SearchHistoryService(db, maxEntries: 3);
  });

  tearDown(() async {
    await db.close();
  });

  test('saves queries, landmarks, and pins with deduplication and cap', () async {
    await history.addQuery('วัดหนองแวง');
    await history.addLandmark(
      const PlaceLandmark(
        id: 'lm1',
        name: 'ศาลจังหวัดพล',
        nameEn: 'Phon Provincial Court',
        placeType: 'justice',
        soi: '',
        road: '',
        lat: 15.8156,
        lng: 102.5985,
      ),
    );
    await history.addPin(
      HousePin(
        id: 'p1',
        houseNo: '99/1',
        moo: '4',
        roadOrSoi: '',
        subdistrict: 'เมืองพล',
        district: 'พล',
        province: 'ขอนแก่น',
        lat: 15.8160,
        lng: 102.5990,
        visitStatus: 'PENDING_VISIT',
        note: '',
        assignee: '',
        recipientName: '',
        recipientRole: '',
        version: 1,
        syncStatus: 'PENDING',
        updatedAt: DateTime.utc(2026, 1, 1),
      ),
    );

    var items = await history.load();
    expect(items.length, 3);
    expect(items[0].kind, SearchHistoryKind.pin);
    expect(items[0].label, 'บ้านเลขที่ 99/1 ม.4');
    expect(items[1].kind, SearchHistoryKind.landmark);
    expect(items[1].lat, closeTo(15.8156, 1e-6));
    expect(items[2].kind, SearchHistoryKind.query);

    // Re-adding existing query moves it to the top without duplicating.
    items = await history.addQuery('วัดหนองแวง');
    expect(items.length, 3);
    expect(items[0].label, 'วัดหนองแวง');

    // Adding a 4th distinct item trims to maxEntries (3).
    items = await history.addQuery('ตลาดสดบ้านไผ่');
    expect(items.length, 3);
    expect(items.map((e) => e.label).toList(), [
      'ตลาดสดบ้านไผ่',
      'วัดหนองแวง',
      'บ้านเลขที่ 99/1 ม.4',
    ]);
  });

  test('removeAt and clear update persisted history', () async {
    await history.addQuery('พล');
    await history.addQuery('บ้านไผ่');

    var items = await history.removeAt(0);
    expect(items.length, 1);
    expect(items.single.label, 'พล');

    await history.clear();
    items = await history.load();
    expect(items, isEmpty);
  });
}
