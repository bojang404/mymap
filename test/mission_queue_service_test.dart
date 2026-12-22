import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:osm_pinmap_offline/core/db/app_database.dart';
import 'package:osm_pinmap_offline/core/routing/mission_queue_service.dart';

void main() {
  test('MissionQueueService persists and restores mixed house + waypoint stops', () async {
    final db = AppDatabase(NativeDatabase.memory());
    final stops = [
      const MissionStop(
        id: 'pin_1',
        kind: MissionStopKind.housePin,
        label: 'บ้านเลขที่ 45 ม.2 ต.โสกนกเต็น',
        subtitle: 'อ.พล',
        lat: 15.8338,
        lng: 102.6699,
        pinId: 'p1',
        houseNo: '45',
        moo: '2',
        subdistrict: 'โสกนกเต็น',
      ),
      const MissionStop(
        id: 'wp_fuel',
        kind: MissionStopKind.waypoint,
        label: 'ปตท. เมืองพล',
        subtitle: 'จุดแวะ • ปั๊มน้ำมัน',
        lat: 15.8100,
        lng: 102.5985,
        category: 'fuel',
      ),
    ];

    await MissionQueueService.save(
      db,
      MissionQueueState(
        stops: stops,
        currentIndex: 1,
        visitedCount: 1,
        notHomeCount: 0,
        waypointsDoneCount: 0,
      ),
    );

    final loaded = await MissionQueueService.load(db);
    expect(loaded, isNotNull);
    expect(loaded!.stops.length, 2);
    expect(loaded.currentIndex, 1);
    expect(loaded.visitedCount, 1);
    expect(loaded.stops[0].isHousePin, isTrue);
    expect(loaded.stops[1].isHousePin, isFalse);
    expect(loaded.stops[1].category, 'fuel');

    await MissionQueueService.clear(db);
    expect(await MissionQueueService.load(db), isNull);
    await db.close();
  });

  test('reorderNearestFrom keeps prefix intact and sorts remaining stops nearest-first', () {
    const stops = [
      MissionStop(
        id: 'done',
        kind: MissionStopKind.housePin,
        label: 'Done',
        subtitle: '',
        lat: 15.70,
        lng: 102.50,
        pinId: '0',
      ),
      MissionStop(
        id: 'far',
        kind: MissionStopKind.housePin,
        label: 'Far',
        subtitle: '',
        lat: 16.20,
        lng: 102.90,
        pinId: '1',
      ),
      MissionStop(
        id: 'near',
        kind: MissionStopKind.waypoint,
        label: 'Near 7-Eleven',
        subtitle: '',
        lat: 15.815,
        lng: 102.600,
        category: 'market',
      ),
    ];

    final reordered = MissionQueueService.reorderNearestFrom(stops, 1, 15.810, 102.598);
    expect(reordered[0].id, 'done');
    expect(reordered[1].id, 'near');
    expect(reordered[2].id, 'far');
  });
}
