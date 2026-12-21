import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:osm_pinmap_offline/core/search/longdo_search_service.dart';
import 'package:osm_pinmap_offline/features/pins/pin_editor_sheet.dart';

class _FakeLongdoAdapter implements HttpClientAdapter {
  _FakeLongdoAdapter(this.payload);
  final Map<String, dynamic> payload;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    expect(options.queryParameters['key'], 'test-key');
    expect(options.queryParameters['locale'], 'th');
    return ResponseBody.fromString(
      jsonEncode(payload),
      200,
      headers: {
        Headers.contentTypeHeader: ['application/json; charset=utf-8'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  test('parses Longdo Search API results and deduplicates nearby identical names', () async {
    final dio = Dio()
      ..httpClientAdapter = _FakeLongdoAdapter({
        'data': [
          {
            'id': 'A1',
            'name': 'ศาลจังหวัดพล',
            'lat': 15.80757,
            'lon': 102.60117,
            'address': '332 ถนนเมืองพล ต.เมืองพล อ.พล จ.ขอนแก่น',
            'type': 'poi',
          },
          {
            'id': 'A2',
            'name': 'ศาลจังหวัดพล',
            'lat': 15.80758,
            'lon': 102.60116,
            'address': 'ซ้ำระยะใกล้',
            'type': 'poi',
          },
          {
            'id': 'A3',
            'name': 'บ้านเลขที่ 99 หมู่ 4 ต.เมืองพล',
            'lat': 15.81200,
            'lon': 102.59800,
            'address': 'อ.พล จ.ขอนแก่น',
            'type': 'address',
          },
        ],
      });

    final service = LongdoSearchService(dio: dio, apiKey: 'test-key');
    expect(service.isConfigured, isTrue);

    final hits = await service.search('ศาลจังหวัดพล', nearLat: 15.81, nearLng: 102.60);
    expect(hits.length, 2);
    expect(hits[0].name, 'ศาลจังหวัดพล');
    expect(hits[0].address, contains('332'));
    expect(hits[1].name, contains('บ้านเลขที่ 99'));
  });

  test('returns empty list when apiKey is empty', () async {
    final service = LongdoSearchService(apiKey: '');
    expect(service.isConfigured, isFalse);
    expect(await service.search('พล'), isEmpty);
  });

  test('parseThaiAddressPrefill extracts houseNo, moo, road, subdistrict, district from Longdo result', () {
    final parsed = parseThaiAddressPrefill(
      'ศาลจังหวัดพล',
      '332 ถนนเมืองพล ซอย 5 หมู่ 2 ตำบลเมืองพล อำเภอพล จังหวัดขอนแก่น 40120',
    );
    expect(parsed.houseNo, '332');
    expect(parsed.moo, '2');
    expect(parsed.road, 'เมืองพล');
    expect(parsed.soi, '5');
    expect(parsed.subdistrict, 'เมืองพล');
    expect(parsed.district, 'พล');
    expect(parsed.note, contains('ศาลจังหวัดพล'));
  });

  test('parseThaiAddressPrefill supports multi-word soi, highways, and road-only addresses', () {
    final split = parseThaiAddressPrefill(
      'จุดปักหมุด',
      'ซอย ประชาคมร่วมใจ 1 ถนนศรีจันทร์ ต.ในเมือง อ.เมืองขอนแก่น จ.ขอนแก่น 40000',
    );
    expect(split.soi, 'ประชาคมร่วมใจ 1');
    expect(split.road, 'ศรีจันทร์');
    expect(split.subdistrict, 'ในเมือง');
    expect(split.district, 'เมืองขอนแก่น');

    final highway = parseThaiAddressPrefill(
      'บ้านหนองแก',
      'ทางหลวงแผ่นดินหมายเลข 2440 ต.บ้านไผ่ อ.บ้านไผ่ จ.ขอนแก่น 40110',
    );
    expect(highway.soi, '');
    expect(highway.road, 'ทางหลวงแผ่นดินหมายเลข 2440');
    expect(highway.subdistrict, 'บ้านไผ่');
    expect(highway.district, 'บ้านไผ่');
  });
}
