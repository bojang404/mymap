import 'package:flutter_test/flutter_test.dart';
import 'package:osm_pinmap_offline/core/db/app_database.dart';
import 'package:osm_pinmap_offline/core/map/landmark_deduplicator.dart';

PlaceLandmark _lm({
  required String id,
  required String name,
  String nameEn = '',
  String placeType = 'fuel',
  required double lat,
  required double lng,
}) {
  return PlaceLandmark(
    id: id,
    name: name,
    nameEn: nameEn,
    placeType: placeType,
    soi: '',
    road: '',
    lat: lat,
    lng: lng,
  );
}

void main() {
  test('Thai-named POI suppresses nearby English-only POI in same category', () {
    final items = [
      _lm(id: 'reg_1', name: 'PTT Station', placeType: 'fuel', lat: 15.8151, lng: 102.6001),
      _lm(id: 'kk_1', name: 'ปตท. เมืองพล', placeType: 'fuel', lat: 15.8152, lng: 102.6002),
    ];

    final deduped = LandmarkDeduplicator.deduplicate(items);
    expect(deduped.length, 1);
    expect(deduped.first.id, 'kk_1');
  });

  test('Distinct official Moo villages (ม.1 vs ม.2) are never merged even when close', () {
    final items = [
      _lm(
        id: 'kk8_moo_1',
        name: 'บ้านหนองผือ ม.1 ต.บ้านไผ่ อ.บ้านไผ่',
        placeType: 'moo_village',
        lat: 16.1000,
        lng: 102.7160,
      ),
      _lm(
        id: 'kk8_moo_2',
        name: 'บ้านหนองผือ ม.2 ต.บ้านไผ่ อ.บ้านไผ่',
        placeType: 'moo_village',
        lat: 16.1004,
        lng: 102.7163,
      ),
    ];

    final deduped = LandmarkDeduplicator.deduplicate(items);
    expect(deduped.length, 2);
  });

  test('Core kk8_moo_ village beats overlapping add-on thv_ village at same spot', () {
    final items = [
      _lm(
        id: 'thv_123',
        name: 'บ้านหนองผือ ต.บ้านไผ่ อ.บ้านไผ่ จ.ขอนแก่น',
        placeType: 'village',
        lat: 16.1001,
        lng: 102.7161,
      ),
      _lm(
        id: 'kk8_moo_0',
        name: 'บ้านหนองผือ ม.1 ต.บ้านไผ่ อ.บ้านไผ่',
        placeType: 'moo_village',
        lat: 16.1004,
        lng: 102.7162,
      ),
    ];

    final deduped = LandmarkDeduplicator.deduplicate(items);
    expect(deduped.length, 1);
    expect(deduped.first.id, 'kk8_moo_0');
  });

  test('Different categories at the exact same location are both preserved', () {
    final items = [
      _lm(id: 'poi_1', name: 'วัดบ้านไผ่', placeType: 'temple', lat: 16.0600, lng: 102.7300),
      _lm(id: 'poi_2', name: 'Ban Phai School', placeType: 'school', lat: 16.0600, lng: 102.7300),
    ];

    final deduped = LandmarkDeduplicator.deduplicate(items);
    expect(deduped.length, 2);
  });
}
