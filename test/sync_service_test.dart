import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:dio/dio.dart';
import 'package:drift/drift.dart' hide isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:osm_pinmap_offline/core/db/app_database.dart';
import 'package:osm_pinmap_offline/core/sync/sync_service.dart';

class _FakeConnectivity implements Connectivity {
  _FakeConnectivity(this.results);
  List<ConnectivityResult> results;

  @override
  Future<List<ConnectivityResult>> checkConnectivity() async => results;

  @override
  Stream<List<ConnectivityResult>> get onConnectivityChanged => const Stream.empty();
}

typedef _JsonHandler = Map<String, dynamic> Function(Map<String, dynamic> body);

class _FakeHttpAdapter implements HttpClientAdapter {
  _FakeHttpAdapter(this.handler);
  final _JsonHandler handler;
  final List<Map<String, dynamic>> requests = [];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final decoded = options.data is String
        ? jsonDecode(options.data as String) as Map<String, dynamic>
        : Map<String, dynamic>.from(options.data as Map);
    requests.add(decoded);
    final respJson = jsonEncode(handler(decoded));
    return ResponseBody.fromString(
      respJson,
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

class _RedirectingAdapter implements HttpClientAdapter {
  int postCount = 0;
  int getCount = 0;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    if (options.method == 'POST') {
      postCount++;
      return ResponseBody.fromString(
        '<html><title>Moved Temporarily</title></html>',
        302,
        headers: {
          HttpHeaders.locationHeader: ['https://script.googleusercontent.com/macros/echo?token=123'],
          Headers.contentTypeHeader: ['text/html'],
        },
      );
    }
    getCount++;
    return ResponseBody.fromString(
      jsonEncode({
        'ok': true,
        'records': [],
        'has_more': false,
        'next_cursor': '',
      }),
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
  late AppDatabase db;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
  });

  tearDown(() async {
    await db.close();
  });

  Dio makeDio(_FakeHttpAdapter adapter) {
    final dio = Dio();
    dio.httpClientAdapter = adapter;
    return dio;
  }

  test('syncAll short-circuits cleanly when offline', () async {
    final adapter = _FakeHttpAdapter((_) => {'ok': true});
    final service = SyncService(
      db: db,
      webAppUrl: 'https://script.google.com/macros/s/fake/exec',
      dio: makeDio(adapter),
      connectivity: _FakeConnectivity([ConnectivityResult.none]),
    );

    final summary = await service.syncAll();
    expect(summary.offline, isTrue);
    expect(adapter.requests, isEmpty);
  });

  test('syncAll pushes pending batch (APPLIED + CONFLICT) and pulls deltas without clobbering local edits', () async {
    final now = DateTime.utc(2026, 12, 20, 10, 0);
    await db.upsertPinsBatch([
      HousePinsCompanion.insert(
        id: 'pin-ok',
        version: const Value(1),
        houseNo: '11',
        lat: 15.8165,
        lng: 102.6012,
        syncStatus: const Value('PENDING'),
        updatedAt: now,
      ),
      HousePinsCompanion.insert(
        id: 'pin-conflict',
        version: const Value(1),
        houseNo: '22',
        lat: 15.8170,
        lng: 102.6020,
        syncStatus: const Value('PENDING'),
        updatedAt: now.add(const Duration(seconds: 1)),
      ),
    ]);

    final adapter = _FakeHttpAdapter((body) {
      final action = body['action'];
      if (action == 'sync_batch') {
        return {
          'ok': true,
          'batch_id': body['batch_id'],
          'results': [
            {
              'id': 'pin-ok',
              'status': 'APPLIED',
              'server_version': 2,
              'updated_at': '2026-12-20T10:05:00.000Z',
            },
            {
              'id': 'pin-conflict',
              'status': 'CONFLICT',
              'reason': 'VERSION_MISMATCH',
              'server_version': 4,
              'server_record': {
                'id': 'pin-conflict',
                'version': 4,
                'house_no': '22-server',
                'lat': 15.8170,
                'lng': 102.6020,
                'updated_at': '2026-12-20T10:04:00.000Z',
              },
              'client_record': {'id': 'pin-conflict', 'house_no': '22'},
            },
          ],
        };
      }
      if (action == 'pull_delta') {
        return {
          'ok': true,
          'has_more': false,
          'next_cursor': '2026-12-20T10:06:00.000Z',
          'records': [
            // Should NOT overwrite local CONFLICT pin
            {
              'id': 'pin-conflict',
              'version': 4,
              'house_no': '22-server',
              'lat': 15.8170,
              'lng': 102.6020,
              'updated_at': '2026-12-20T10:04:00.000Z',
            },
            // Brand new pin from another field user
            {
              'id': 'pin-remote',
              'version': 1,
              'house_no': '33/9',
              'district': 'บ้านไผ่',
              'lat': 16.0591,
              'lng': 102.7305,
              'updated_at': '2026-12-20T10:06:00.000Z',
            },
          ],
        };
      }
      return {'ok': false, 'error': 'UNKNOWN'};
    });

    final service = SyncService(
      db: db,
      webAppUrl: 'https://script.google.com/macros/s/fake/exec',
      dio: makeDio(adapter),
      connectivity: _FakeConnectivity([ConnectivityResult.wifi]),
    );

    final summary = await service.syncAll();
    expect(summary.offline, isFalse);
    expect(summary.pushedCount, 1);
    expect(summary.pulledCount, 1);
    expect(summary.conflicts.length, 1);
    expect(summary.photosUploaded, 0);

    final pinOk = await db.getPinById('pin-ok');
    expect(pinOk!.syncStatus, 'SYNCED');
    expect(pinOk.version, 2);

    final pinConflict = await db.getPinById('pin-conflict');
    expect(pinConflict!.syncStatus, 'CONFLICT');
    expect(pinConflict.houseNo, '22'); // local edit preserved until resolved

    final pinRemote = await db.getPinById('pin-remote');
    expect(pinRemote, isNotNull);
    expect(pinRemote!.district, 'บ้านไผ่');
    expect(pinRemote.syncStatus, 'SYNCED');

    // Resolve conflict by accepting server record
    await service.resolveConflict(
      'pin-conflict',
      keepServer: true,
      serverRecord: summary.conflicts.first.serverRecord,
    );
    final resolved = await db.getPinById('pin-conflict');
    expect(resolved!.houseNo, '22-server');
    expect(resolved.version, 4);
    expect(resolved.syncStatus, 'SYNCED');
  });

  test('handles Google Apps Script HTTP 302 redirect from POST to GET', () async {
    final adapter = _RedirectingAdapter();
    final dio = Dio()..httpClientAdapter = adapter;
    final service = SyncService(
      db: db,
      webAppUrl: 'https://script.google.com/macros/s/fake/exec',
      dio: dio,
      connectivity: _FakeConnectivity([ConnectivityResult.wifi]),
    );

    final summary = await service.syncAll();
    expect(summary.errors, isEmpty);
    expect(adapter.postCount, 1);
    expect(adapter.getCount, 1);
  });

  test('opt-in uploadPendingPhotos uploads queued photo and records photoDriveId', () async {
    final tmpDir = await Directory.systemTemp.createTemp('pinmap_photo_test_');
    final photoFile = File('${tmpDir.path}/sample.jpg');
    await photoFile.writeAsBytes([0xFF, 0xD8, 0xFF, 0xD9]);

    try {
      await db.upsertPin(
        HousePinsCompanion.insert(
          id: 'pin-photo',
          version: const Value(2),
          houseNo: '55',
          lat: 15.8165,
          lng: 102.6012,
          photoPath: Value(photoFile.path),
          syncStatus: const Value('SYNCED'),
          updatedAt: DateTime.now().toUtc(),
        ),
      );

      final adapter = _FakeHttpAdapter((body) {
        if (body['action'] == 'upload_photo') {
          return {
            'ok': true,
            'id': body['pin_id'],
            'status': 'APPLIED',
            'photo_drive_id': 'drive_abc123',
            'server_version': 3,
          };
        }
        return {'ok': true, 'records': [], 'has_more': false, 'next_cursor': ''};
      });

      final service = SyncService(
        db: db,
        webAppUrl: 'https://script.google.com/macros/s/fake/exec',
        dio: makeDio(adapter),
        connectivity: _FakeConnectivity([ConnectivityResult.mobile]),
      );

      final summary = await service.syncAll(enablePhotoSync: true);
      expect(summary.photosUploaded, 1);

      final updated = await db.getPinById('pin-photo');
      expect(updated!.photoDriveId, 'drive_abc123');
      expect(updated.version, 3);
    } finally {
      await tmpDir.delete(recursive: true);
    }
  });
}
