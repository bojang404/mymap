import 'dart:convert';
import 'dart:typed_data';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:dio/dio.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:osm_pinmap_offline/core/db/app_database.dart';
import 'package:osm_pinmap_offline/core/sync/supabase_sync_service.dart';

class _OnlineConnectivity implements Connectivity {
  @override
  Future<List<ConnectivityResult>> checkConnectivity() async => [ConnectivityResult.wifi];

  @override
  Stream<List<ConnectivityResult>> get onConnectivityChanged => const Stream.empty();
}

class _FakeSupabaseAdapter implements HttpClientAdapter {
  final List<RequestOptions> requests = [];

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    if (options.method == 'POST' && options.path.contains('rpc/list_officers')) {
      final officers = [
        {
          'id': 'o1',
          'username': 'naruya',
          'officerName': 'นางนฤยา ประชานันท์',
          'deliveryArea': 'อ.ชนบท, อ.พล',
          'role': 'officer',
        },
      ];
      return ResponseBody.fromString(jsonEncode(officers), 200, headers: {
        Headers.contentTypeHeader: ['application/json'],
      });
    }
    if (options.method == 'POST' || options.method == 'DELETE') {
      return ResponseBody.fromString('', 200, headers: {
        Headers.contentTypeHeader: ['application/json'],
      });
    }
    if (options.method == 'GET' && options.path.contains('village_overrides')) {
      final overrides = [
        {
          'id': 'ov1',
          'a': 'พล',
          't': 'เมืองพล',
          'm': 'บ้านเมืองพล',
          'moo': '1',
          'soi': '3',
          'road': 'มิตรภาพ',
          'lat': 15.8161,
          'lon': 102.5981,
          'type': 'หมู่บ้าน',
          'deleted': false,
        },
      ];
      return ResponseBody.fromString(jsonEncode(overrides), 200, headers: {
        Headers.contentTypeHeader: ['application/json'],
      });
    }
    if (options.method == 'GET' && options.path.contains('delivery_records')) {
      final rows = [
        {
          'id': '11111111-1111-4111-8111-111111111111',
          'timestamp_th': '22/12/2569 10:00:00',
          'black_case_number': 'ผบE 999/2569',
          'red_case_number': 'ผบE 45/2569',
          'due_date': '30/12/2569',
          'party_name': 'นายสมหมาย ใจดี',
          'party_role': 'จำเลยที่ 1',
          'document_type': 'คำบังคับ',
          'delivery_status': 'ปิดหมาย',
          'lat': 15.8165,
          'lng': 102.5988,
          'house_no': '55/2',
          'moo': '4',
          'village_name': 'บ้านเมืองพล',
          'soi': '5',
          'road': 'มิตรภาพ',
          'subdistrict': 'เมืองพล',
          'district': 'พล',
          'province': 'ขอนแก่น',
          'note': 'ปิดหมายไว้หน้าบ้าน',
          'officer_name': 'จนท.กิตติ',
          'image_url': 'https://drive.google.com/uc?id=abc123',
          'updated_at': '2026-12-22T09:00:00Z',
        },
      ];
      return ResponseBody.fromString(jsonEncode(rows), 200, headers: {
        Headers.contentTypeHeader: ['application/json'],
      });
    }
    return ResponseBody.fromString('[]', 200);
  }
}

void main() {
  late AppDatabase db;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
  });

  tearDown(() async {
    await db.close();
  });

  test('SupabaseSyncService preserves full case numbers, soi/road, docType, deletes, and village_overrides', () async {
    // 1. Active PENDING pin to push
    await db.into(db.housePins).insert(
          HousePinsCompanion.insert(
            id: '22222222-2222-4222-8222-222222222222',
            houseNo: '101',
            moo: const Value('1'),
            roadOrSoi: const Value('ซอย 7 ถนน เสริมสวาสดิ์'),
            subdistrict: const Value('เมืองพล'),
            district: const Value('พล'),
            refCode: const Value('ผบE 888/2569 / แดง:ผบE 12/2569'),
            note: const Value('คำบังคับ | [ผลส่ง: ส่งได้ (รับหมายไว้)] | พบเจ้าบ้านรับหมาย'),
            visitStatus: const Value('VISITED'),
            lat: 15.8170,
            lng: 102.5990,
            recipientName: const Value('นางมาลี'),
            recipientRole: const Value('เจ้าบ้าน'),
            syncStatus: const Value('PENDING'),
            updatedAt: DateTime.now().toUtc(),
          ),
        );
    // 2. Soft-deleted PENDING pin to DELETE on Supabase
    await db.into(db.housePins).insert(
          HousePinsCompanion.insert(
            id: '33333333-3333-4333-8333-333333333333',
            houseNo: '999',
            lat: 15.81,
            lng: 102.59,
            syncStatus: const Value('PENDING'),
            deletedAt: Value(DateTime.now().toUtc()),
            updatedAt: DateTime.now().toUtc(),
          ),
        );

    final adapter = _FakeSupabaseAdapter();
    final dio = Dio()..httpClientAdapter = adapter;
    final svc = SupabaseSyncService(
      db: db,
      supabaseUrl: 'https://tkgwyodlexminnapcatj.supabase.co',
      supabaseAnonKey: 'sb_publishable_test_key_123',
      dio: dio,
      connectivity: _OnlineConnectivity(),
    );

    final res = await svc.syncNow();
    expect(res.offline, isFalse);
    expect(res.errors, isEmpty);
    expect(res.pushedCount, 2); // 1 upsert + 1 delete
    expect(res.pulledCount, 1);

    // Verify sb_publishable_ key never sends Authorization Bearer header
    for (final req in adapter.requests) {
      expect(req.headers['apikey'], 'sb_publishable_test_key_123');
      expect(req.headers.containsKey('Authorization'), isFalse);
    }

    // Verify pushed payload preserves full black/red case numbers, split soi/road, docType, and omits empty image_url
    final postReq = adapter.requests.firstWhere((r) => r.method == 'POST');
    final sent = jsonDecode(postReq.data as String) as Map<String, dynamic>;
    expect(sent['black_case_number'], 'ผบE 888/2569');
    expect(sent['red_case_number'], 'ผบE 12/2569');
    expect(sent['document_type'], 'คำบังคับ');
    expect(sent['soi'], '7');
    expect(sent['road'], 'เสริมสวาสดิ์');
    expect(sent['delivery_status'], 'ส่งได้ (รับหมายไว้)');
    expect(sent.containsKey('image_url'), isFalse);

    // Verify DELETE was sent for soft-deleted pin
    final delReq = adapter.requests.firstWhere((r) => r.method == 'DELETE');
    expect(delReq.queryParameters['id'], 'eq.33333333-3333-4333-8333-333333333333');

    // Verify pulled Court Pin Map record kept docType, dueDate, redCase, clean soi/road
    final pulled = await db.getPinById('11111111-1111-4111-8111-111111111111');
    expect(pulled, isNotNull);
    expect(pulled!.houseNo, '55/2');
    expect(pulled.refCode, 'ผบE 999/2569 / แดง:ผบE 45/2569');
    expect(pulled.roadOrSoi, 'ซอย 5 ถนน มิตรภาพ');
    expect(pulled.note, contains('คำบังคับ'));
    expect(pulled.note, contains('30/12/2569'));
    expect(pulled.photoDriveId, 'https://drive.google.com/uc?id=abc123');

    // Verify village_overrides was synced into place_landmarks
    final landmarks = await db.searchLandmarks('บ้านเมืองพล', limit: 5);
    expect(landmarks.any((l) => l.id == 'cpm_ov_ov1'), isTrue);

    // Verify fetchOfficers reads rpc/list_officers and syncNow uses ilike officer filter
    final officers = await svc.fetchOfficers();
    expect(officers.length, 1);
    expect(officers.first.officerName, 'นางนฤยา ประชานันท์');
    expect(officers.first.deliveryArea, 'อ.ชนบท, อ.พล');

    await svc.syncNow(officerFilter: 'นฤยา');
    final filteredGet = adapter.requests.lastWhere(
      (r) => r.method == 'GET' && r.path.contains('delivery_records'),
    );
    expect(filteredGet.uri.queryParameters['officer_name'], 'ilike.*นฤยา*');
  });
}
