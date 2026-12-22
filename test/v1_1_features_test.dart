import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:osm_pinmap_offline/core/db/app_database.dart';
import 'package:osm_pinmap_offline/core/io/camera_photo_service.dart';
import 'package:osm_pinmap_offline/core/io/qr_pin_codec.dart';
import 'package:osm_pinmap_offline/core/routing/route_service.dart';
import 'package:osm_pinmap_offline/core/routing/trip_log_service.dart';
import 'package:osm_pinmap_offline/features/navigation/in_app_nav_controller.dart';

void main() {
  test('Photo watermark formats Date + Coordinates + HouseNo with NO time', () {
    final lines = CameraPhotoService.formatWatermarkLines(
      houseNo: '45/2',
      moo: '2',
      subdistrict: 'โสกนกเต็น',
      lat: 15.833840,
      lng: 102.669988,
      date: DateTime(2026, 12, 21, 19, 35, 42),
    );
    expect(lines.length, 2);
    expect(lines[0], 'บ้านเลขที่ 45/2 ม.2 ต.โสกนกเต็น');
    expect(lines[1], contains('วันที่ 21/12/2569'));
    expect(lines[1], contains('15.833840, 102.669988'));
    // Must NOT contain time (HH:mm)
    expect(lines.join(' '), isNot(contains('19:35')));
    expect(lines.join(' '), isNot(contains(':')));
  });

  test('InAppNavController detects off-route deviation and triggers Auto-Reroute', () async {
    final spoken = <String>[];
    var rerouteCount = 0;
    final route = RouteEstimate(
      distanceKm: 2.0,
      durationMinutes: 4,
      isOfflineEstimate: true,
      polyline: const [
        (15.8100, 102.6000),
        (15.8200, 102.6000),
      ],
      steps: const [
        RouteStep(
          maneuverType: 'depart',
          modifier: 'straight',
          roadName: '',
          roadRef: '',
          distanceMeters: 1100,
          durationSeconds: 120,
          lat: 15.8100,
          lng: 102.6000,
        ),
        RouteStep(
          maneuverType: 'arrive',
          modifier: 'straight',
          roadName: '',
          roadRef: '',
          distanceMeters: 0,
          durationSeconds: 0,
          lat: 15.8200,
          lng: 102.6000,
        ),
      ],
    );

    final nav = InAppNavController(
      route: route,
      destinationLabel: 'บ้านเลขที่ 45',
      speechOverride: (t) async => spoken.add(t),
      onOffRoute: (lat, lng) async {
        rerouteCount++;
      },
    );

    // On-route point -> ~0m
    expect(
      InAppNavController.distanceToPolylineMeters(15.8150, 102.6000, route.polyline),
      lessThan(5.0),
    );

    // 2 consecutive off-route updates (~200m east) trigger Auto-Reroute
    nav.updatePosition(15.8150, 102.6020);
    expect(rerouteCount, 0);
    nav.updatePosition(15.8152, 102.6022);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(rerouteCount, 1);
    expect(spoken.any((s) => s.contains('คำนวณเส้นทางใหม่')), isTrue);
  });

  test('TripLogService tracks distance and builds valid GPX 1.1', () {
    final db = AppDatabase(NativeDatabase.memory());
    final service = TripLogService(db);

    expect(service.addPoint(15.8100, 102.6000, 1700000000000), isTrue);
    // Tiny jitter (< 12m) ignored
    expect(service.addPoint(15.81001, 102.60001, 1700000005000), isFalse);
    // Valid ~1.1km move north
    expect(service.addPoint(15.8200, 102.6000, 1700000060000), isTrue);
    expect(service.distanceKm, greaterThan(1.0));

    final gpx = TripLogService.buildGpxString(
      TripLog(
        id: 't1',
        title: 'ลงพื้นที่ทดสอบ',
        startedAt: DateTime.utc(2026, 12, 21, 9, 0),
        endedAt: DateTime.utc(2026, 12, 21, 9, 30),
        distanceKm: 1.11,
        durationMinutes: 30,
        pointsJson: '[[15.81,102.6,1700000000000],[15.82,102.6,1700000060000]]',
        assignee: 'ทีม A',
      ),
    );
    expect(gpx, contains('<gpx version="1.1"'));
    expect(gpx, contains('<trkpt lat="15.810000" lon="102.600000">'));
    expect(gpx, contains('ลงพื้นที่ทดสอบ'));
    db.close();
  });

  test('QrPinCodec round-trips pins with assignee and imports into DB without duplicates', () async {
    final db = AppDatabase(NativeDatabase.memory());
    final now = DateTime.now().toUtc();
    final sample = HousePin(
      id: 'p1',
      version: 1,
      houseNo: '108/1',
      moo: '2',
      roadOrSoi: 'ซอย 3',
      subdistrict: 'โสกนกเต็น',
      district: 'พล',
      province: 'ขอนแก่น',
      zoneCode: 'Z01',
      refCode: null,
      lat: 15.83384,
      lng: 102.669988,
      gpsAccuracy: 5.0,
      visitStatus: 'VISITED',
      note: 'พบเจ้าบ้าน',
      photoPath: null,
      photoDriveId: null,
      assignee: 'ทีม A',
      recipientName: 'นายสมชาย',
      recipientRole: 'เจ้าบ้าน',
      syncStatus: 'SYNCED',
      deletedAt: null,
      updatedAt: now,
    );

    final encoded = QrPinCodec.encodePins([sample]);
    expect(QrPinCodec.isMyMapQrPayload(encoded), isTrue);

    final decoded = QrPinCodec.decodePins(encoded);
    expect(decoded.length, 1);
    expect(decoded.first.houseNo, '108/1');
    expect(decoded.first.assignee, 'ทีม A');
    expect(decoded.first.subdistrict, 'โสกนกเต็น');

    final firstImport = await QrPinCodec.importPayloadIntoDb(db, encoded);
    expect(firstImport, 1);
    final secondImport = await QrPinCodec.importPayloadIntoDb(db, encoded);
    expect(secondImport, 0);

    // Also verify VisitLogs table on schema v4
    await db.insertVisitLog(
      VisitLogsCompanion.insert(
        id: 'v1',
        pinId: 'p1',
        visitStatus: const Value('NOT_HOME'),
        note: const Value('รอบแรกไม่พบตัว'),
        assignee: const Value('ทีม A'),
        visitedAt: now,
      ),
    );
    final logs = await db.getVisitLogsForPin('p1');
    expect(logs.length, 1);
    expect(logs.first.visitStatus, 'NOT_HOME');
    await db.close();
  });
}
