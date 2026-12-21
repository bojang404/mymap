import 'package:flutter_test/flutter_test.dart';
import 'package:osm_pinmap_offline/core/routing/route_service.dart';
import 'package:osm_pinmap_offline/features/navigation/in_app_nav_controller.dart';

void main() {
  test('RouteStep formats natural Thai turn-by-turn instructions', () {
    const leftTurn = RouteStep(
      maneuverType: 'turn',
      modifier: 'left',
      roadName: 'ถนนมิตรภาพ',
      roadRef: '2',
      distanceMeters: 450,
      durationSeconds: 30,
      lat: 15.82,
      lng: 102.60,
    );
    expect(leftTurn.instructionTh, 'เลี้ยวซ้ายเข้า ถนนมิตรภาพ ทล.2');

    const arrive = RouteStep(
      maneuverType: 'arrive',
      modifier: 'straight',
      roadName: '',
      roadRef: '',
      distanceMeters: 0,
      durationSeconds: 0,
      lat: 15.83,
      lng: 102.61,
    );
    expect(arrive.instructionTh, 'ถึงปลายทางแล้ว');
  });

  test('InAppNavController advances turn steps and speaks Thai prompts on GPS movement', () {
    final spoken = <String>[];
    final route = RouteEstimate(
      distanceKm: 2.5,
      durationMinutes: 4,
      isOfflineEstimate: false,
      polyline: const [
        (15.8100, 102.6000),
        (15.8150, 102.6000),
        (15.8200, 102.6050),
      ],
      steps: const [
        RouteStep(
          maneuverType: 'depart',
          modifier: 'straight',
          roadName: 'ซอย 1',
          roadRef: '',
          distanceMeters: 550,
          durationSeconds: 60,
          lat: 15.8100,
          lng: 102.6000,
        ),
        RouteStep(
          maneuverType: 'turn',
          modifier: 'right',
          roadName: 'ถนนมิตรภาพ',
          roadRef: '2',
          distanceMeters: 800,
          durationSeconds: 60,
          lat: 15.8150,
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
          lng: 102.6050,
        ),
      ],
    );

    final nav = InAppNavController(
      route: route,
      destinationLabel: 'บ้านเลขที่ 12/3',
      speechOverride: (text) async => spoken.add(text),
    );

    // 1. Approaching step 1 (~110m away) -> speaks approach warning
    nav.updatePosition(15.8140, 102.6000);
    expect(nav.currentStepIndex, 1);
    expect(nav.arrived, isFalse);
    expect(spoken.any((s) => s.contains('เลี้ยวขวาเข้า ถนนมิตรภาพ')), isTrue);

    // 2. Reach step 1 maneuver point -> advances to step 2 (arrive)
    nav.updatePosition(15.8150, 102.6000);
    expect(nav.currentStepIndex, 2);

    // 3. Arrive within 30m of destination -> sets arrived = true
    nav.updatePosition(15.8200, 102.6050);
    expect(nav.arrived, isTrue);
    expect(spoken.any((s) => s.contains('ถึงปลายทาง')), isTrue);

    nav.dispose();
  });
}
