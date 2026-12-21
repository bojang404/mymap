import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:osm_pinmap_offline/core/io/google_maps_io_service.dart';
import 'package:osm_pinmap_offline/core/routing/offline_road_router.dart';
import 'package:osm_pinmap_offline/core/routing/route_service.dart';

class _FakeOsrmAdapter implements HttpClientAdapter {
  _FakeOsrmAdapter(this.payload, {this.fail = false});
  final Map<String, dynamic> payload;
  final bool fail;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    if (fail) {
      throw DioException(requestOptions: options, message: 'Offline');
    }
    return ResponseBody.fromString(
      jsonEncode(payload),
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  test('estimateOffline computes reasonable rural distance and ETA between Phon and Ban Phai', () {
    final service = RouteService();
    // Phon (15.8165, 102.6012) -> Ban Phai (16.0591, 102.7305) ~30km straight
    final est = service.estimateOffline(
      fromLat: 15.8165,
      fromLng: 102.6012,
      toLat: 16.0591,
      toLng: 102.7305,
    );
    expect(est.isOfflineEstimate, isTrue);
    expect(est.distanceKm, greaterThan(30));
    expect(est.distanceKm, lessThan(50));
    expect(est.durationMinutes, greaterThan(35));
    expect(est.polyline.length, 2);
  });

  test('calculateRoute prefers main numbered highway alternative over rural shortcut', () async {
    final osrmPayload = {
      'code': 'Ok',
      'routes': [
        // Route 0: slightly faster rural shortcut without highway refs
        {
          'distance': 15000.0,
          'duration': 1200.0, // 20 min
          'geometry': {
            'type': 'LineString',
            'coordinates': [
              [102.6012, 15.8165],
              [102.7305, 16.0591],
            ],
          },
          'legs': [
            {
              'steps': [
                {'distance': 15000.0, 'name': 'ทางหลวงชนบท', 'ref': ''},
              ],
            }
          ],
        },
        // Route 1: main Highway 2 (Mittraphap), 1 min slower (<20%) but stays on main highway
        {
          'distance': 16500.0,
          'duration': 1260.0, // 21 min
          'geometry': {
            'type': 'LineString',
            'coordinates': [
              [102.6012, 15.8165],
              [102.6500, 15.9500],
              [102.7305, 16.0591],
            ],
          },
          'legs': [
            {
              'steps': [
                {'distance': 15500.0, 'name': 'ถนนมิตรภาพ', 'ref': '2'},
                {'distance': 1000.0, 'name': 'ซอยย่อย', 'ref': ''},
              ],
            }
          ],
        },
      ],
    };

    final dio = Dio()..httpClientAdapter = _FakeOsrmAdapter(osrmPayload);
    final service = RouteService(dio: dio);

    final route = await service.calculateRoute(
      fromLat: 15.8165,
      fromLng: 102.6012,
      toLat: 16.0591,
      toLng: 102.7305,
    );

    expect(route.isOfflineEstimate, isFalse);
    expect(route.distanceKm, closeTo(16.5, 0.01));
    expect(route.durationMinutes, 21);
    expect(route.routeSummary, contains('ทล.2'));
    expect(route.polyline.length, 3);
  });

  test('calculateRoute falls back to offline estimate when OSRM is unreachable', () async {
    final dio = Dio()..httpClientAdapter = _FakeOsrmAdapter(const {}, fail: true);
    final service = RouteService(dio: dio);

    final route = await service.calculateRoute(
      fromLat: 15.8165,
      fromLng: 102.6012,
      toLat: 15.8500,
      toLng: 102.6200,
    );

    expect(route.isOfflineEstimate, isTrue);
    expect(route.distanceKm, greaterThan(0));
    expect(route.durationMinutes, greaterThanOrEqualTo(1));
  });

  test('optimizeMultiStop orders stops by nearest-neighbor and builds Google Maps multi-stop URI', () {
    final service = RouteService();
    final stops = [
      (name: 'ไกลสุด', lat: 16.0591, lng: 102.7305),
      (name: 'ใกล้สุด', lat: 15.8200, lng: 102.6050),
      (name: 'กลาง', lat: 15.9000, lng: 102.6500),
    ];

    final plan = service.optimizeMultiStop(
      stops: stops,
      startLat: 15.8165,
      startLng: 102.6012,
      latOf: (s) => s.lat,
      lngOf: (s) => s.lng,
    );

    expect(plan.ordered.map((s) => s.name).toList(), ['ใกล้สุด', 'กลาง', 'ไกลสุด']);
    expect(plan.totalDistanceKm, greaterThan(25));
    expect(plan.totalMinutes, greaterThan(30));

    final uri = GoogleMapsIoService().buildMultiStopUri(
      stops: plan.ordered.map((s) => (s.lat, s.lng)).toList(),
      originLat: 15.8165,
      originLng: 102.6012,
    );
    expect(uri.host, 'www.google.com');
    expect(uri.queryParameters['travelmode'], 'driving');
    expect(uri.queryParameters['waypoints'], contains('|'));
    expect(uri.queryParameters['destination'], '16.059100,102.730500');
  });

  test('OfflineRoadRouter computes real road route & turn steps offline from Phon to Ban Phai', () async {
    final gzBytes = await File('assets/map_packs/kk_8districts_roads.json.gz').readAsBytes();
    const router = OfflineRoadRouter();

    // อ.พล (15.8165, 102.6012) -> อ.บ้านไผ่ (16.0591, 102.7305)
    final route = await router.findRoute(
      fromLat: 15.8165,
      fromLng: 102.6012,
      toLat: 16.0591,
      toLng: 102.7305,
      gzipBytesOverride: gzBytes,
    );

    expect(route, isNotNull);
    expect(route!.isOfflineEstimate, isFalse);
    expect(route.distanceKm, greaterThan(28));
    expect(route.distanceKm, lessThan(45));
    expect(route.polyline.length, greaterThan(40));
    expect(route.steps.length, greaterThanOrEqualTo(3));
    expect(route.routeSummary, contains('ออฟไลน์ตามถนนจริง'));
  });
}
