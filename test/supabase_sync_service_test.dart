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
    if (options.method == 'POST') {
      return ResponseBody.fromString('', 201, headers: {
        Headers.contentTypeHeader: ['application/json'],
      });
    }
    if (options.method == 'GET') {
      final rows = [
        {
          'id': '11111111-1111-4111-8111-111111111111',
          'timestamp_th': '22/12/2569 10:00:00',
          'black_case_number': 'ผบE 999/2569',
          'red_case_number': '',
          'party_name': 'นายสมหมาย ใจดี',
          'party_role': 'จำเลยที่ 1',
          'document_type': 'หมายเรียกและสำเนาคำฟ้อง',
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
          'image_url': 'ไม่มีรูปภาพ',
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

  test('SupabaseSyncService omits Authorization Bearer for sb_publishable_ keys and syncs 2-way', () async {
    await db.into(db.housePins).insert(
          HousePinsCompanion.insert(
            id: '22222222-2222-4222-8222-222222222222',
            houseNo: '101',
            moo: const Value('1'),
            subdistrict: const Value('เมืองพล'),
            district: const Value('พล'),
            lat: 15.8170,
            lng: 102.5990,
            recipientName: const Value('นางมาลี'),
            recipientRole: const Value('เจ้าบ้าน'),
            syncStatus: const Value('PENDING'),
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
    expect(res.pushedCount, 1);
    expect(res.pulledCount, 1);

    // Verify sb_publishable_ key does NOT send Authorization Bearer header
    expect(adapter.requests.length, 2);
    for (final req in adapter.requests) {
      expect(req.headers['apikey'], 'sb_publishable_test_key_123');
      expect(req.headers.containsKey('Authorization'), isFalse);
    }

    // Verify pulled Court Pin Map record was mapped into local HousePins
    final pulled = await db.getPinById('11111111-1111-4111-8111-111111111111');
    expect(pulled, isNotNull);
    expect(pulled!.houseNo, '55/2');
    expect(pulled.recipientName, 'นายสมหมาย ใจดี');
    expect(pulled.recipientRole, 'จำเลยที่ 1');
    expect(pulled.refCode, 'ผบE 999/2569');
    expect(pulled.visitStatus, 'VISITED');
    expect(pulled.syncStatus, 'SYNCED');
  });
}
