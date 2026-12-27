import 'dart:convert';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:dio/dio.dart';
import 'package:drift/drift.dart';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

import '../config/low_ram_config.dart';
import '../db/app_database.dart';
import '../../features/pins/pin_editor_sheet.dart';

class SyncConflict {
  SyncConflict({
    required this.pinId,
    required this.serverVersion,
    required this.serverRecord,
    required this.clientRecord,
  });

  final String pinId;
  final int serverVersion;
  final Map<String, dynamic> serverRecord;
  final Map<String, dynamic> clientRecord;
}

class SyncSummary {
  const SyncSummary({
    required this.pushedCount,
    required this.pulledCount,
    required this.photosUploaded,
    required this.conflicts,
    required this.errors,
    required this.offline,
  });

  final int pushedCount;
  final int pulledCount;
  final int photosUploaded;
  final List<SyncConflict> conflicts;
  final List<String> errors;
  final bool offline;
}

/// Offline-first serverless sync client for Flutter <-> Google Apps Script Web App.
/// Separates metadata batching (`sync_batch` + `pull_delta`) from opt-in photo
/// uploads (`upload_photo`) to stay within low-RAM device budgets.
class SyncService {
  SyncService({
    required AppDatabase db,
    required String webAppUrl,
    String? apiKey,
    Dio? dio,
    Connectivity? connectivity,
  })  : _db = db,
        _webAppUrl = webAppUrl,
        _apiKey = apiKey,
        _connectivity = connectivity ?? Connectivity(),
        _dio = dio ??
            Dio(
              BaseOptions(
                connectTimeout: const Duration(seconds: 15),
                receiveTimeout: const Duration(seconds: 30),
                followRedirects: true,
                maxRedirects: 5,
                headers: const {'Content-Type': 'application/json'},
              ),
            );

  static const _metaDeviceId = 'device_id';
  static const _metaLastPull = 'last_pull_cursor';

  final AppDatabase _db;
  final String _webAppUrl;
  final String? _apiKey;
  final Dio _dio;
  final Connectivity _connectivity;
  final _uuid = const Uuid();

  bool _isSyncing = false;
  bool get isSyncing => _isSyncing;

  Future<String> getOrCreateDeviceId() async {
    final existing = await _db.getSyncMeta(_metaDeviceId);
    if (existing != null && existing.isNotEmpty) return existing;
    final generated = 'dev_${_uuid.v4()}';
    await _db.setSyncMeta(_metaDeviceId, generated);
    return generated;
  }

  Future<bool> hasNetworkConnection() async {
    final results = await _connectivity.checkConnectivity();
    return results.any((r) => r != ConnectivityResult.none);
  }

  /// Runs full sync cycle: push pending metadata batches -> pull server deltas
  /// -> optionally upload queued photos (disabled by default in MVP).
  Future<SyncSummary> syncAll({
    bool enablePhotoSync = LowRamConfig.enablePhotoSyncByDefault,
    String? zoneCode,
  }) async {
    if (_isSyncing) {
      return const SyncSummary(
        pushedCount: 0,
        pulledCount: 0,
        photosUploaded: 0,
        conflicts: [],
        errors: ['SYNC_ALREADY_RUNNING'],
        offline: false,
      );
    }

    if (_webAppUrl.trim().isEmpty) {
      return const SyncSummary(
        pushedCount: 0,
        pulledCount: 0,
        photosUploaded: 0,
        conflicts: [],
        errors: ['MISSING_WEB_APP_URL'],
        offline: false,
      );
    }

    if (!await hasNetworkConnection()) {
      return const SyncSummary(
        pushedCount: 0,
        pulledCount: 0,
        photosUploaded: 0,
        conflicts: [],
        errors: [],
        offline: true,
      );
    }

    _isSyncing = true;
    int pushed = 0;
    int pulled = 0;
    int photos = 0;
    final conflicts = <SyncConflict>[];
    final errors = <String>[];

    try {
      final pushRes = await pushPendingBatches();
      pushed = pushRes.pushedCount;
      conflicts.addAll(pushRes.conflicts);
      errors.addAll(pushRes.errors);

      pulled = await pullDelta(zoneCode: zoneCode);

      if (enablePhotoSync) {
        photos = await uploadPendingPhotos(errors: errors);
      }
    } catch (e) {
      errors.add(e.toString());
    } finally {
      _isSyncing = false;
    }

    return SyncSummary(
      pushedCount: pushed,
      pulledCount: pulled,
      photosUploaded: photos,
      conflicts: conflicts,
      errors: errors,
      offline: false,
    );
  }

  Future<({int pushedCount, List<SyncConflict> conflicts, List<String> errors})> pushPendingBatches() async {
    final deviceId = await getOrCreateDeviceId();
    int pushedCount = 0;
    final conflicts = <SyncConflict>[];
    final errors = <String>[];

    while (true) {
      final batch = await _db.getPendingSyncPins(limit: LowRamConfig.syncBatchSize);
      if (batch.isEmpty) break;

      final items = batch.map((pin) {
        final key = '${deviceId}_${pin.id}_v${pin.version}_${pin.updatedAt.millisecondsSinceEpoch}';
        return {
          'idempotency_key': key,
          'base_version': pin.version,
          'record': _pinToPayload(pin),
        };
      }).toList(growable: false);

      final payload = <String, dynamic>{
        'action': 'sync_batch',
        'batch_id': _uuid.v4(),
        'device_id': deviceId,
        'items': items,
        if (_apiKey != null && _apiKey.isNotEmpty) 'api_key': _apiKey,
      };

      final data = await _postJson(payload);
      if (data['ok'] != true) {
        errors.add('sync_batch failed: ${data['error'] ?? 'UNKNOWN'}');
        break;
      }

      final results = (data['results'] as List?) ?? const [];
      bool progressed = false;

      for (final raw in results) {
        if (raw is! Map) continue;
        final res = Map<String, dynamic>.from(raw);
        final pinId = res['id']?.toString() ?? '';
        final status = res['status']?.toString() ?? '';

        if (status == 'APPLIED') {
          final serverVersion = (res['server_version'] as num?)?.toInt();
          final updatedAt = DateTime.tryParse(res['updated_at']?.toString() ?? '') ?? DateTime.now().toUtc();
          await (_db.update(_db.housePins)..where((t) => t.id.equals(pinId))).write(
            HousePinsCompanion(
              version: serverVersion != null ? Value(serverVersion) : const Value.absent(),
              syncStatus: const Value('SYNCED'),
              updatedAt: Value(updatedAt),
            ),
          );
          pushedCount++;
          progressed = true;
        } else if (status == 'CONFLICT') {
          await (_db.update(_db.housePins)..where((t) => t.id.equals(pinId))).write(
            const HousePinsCompanion(syncStatus: Value('CONFLICT')),
          );
          conflicts.add(
            SyncConflict(
              pinId: pinId,
              serverVersion: (res['server_version'] as num?)?.toInt() ?? 0,
              serverRecord: Map<String, dynamic>.from((res['server_record'] as Map?) ?? const {}),
              clientRecord: Map<String, dynamic>.from((res['client_record'] as Map?) ?? const {}),
            ),
          );
          progressed = true;
        } else {
          errors.add('pin $pinId: ${res['reason'] ?? 'ERROR'}');
        }
      }

      // Stop if no rows left PENDING state to avoid an infinite loop.
      if (!progressed || batch.length < LowRamConfig.syncBatchSize) {
        break;
      }
    }

    return (pushedCount: pushedCount, conflicts: conflicts, errors: errors);
  }

  Future<int> pullDelta({String? zoneCode, int pageSize = 200}) async {
    int totalPulled = 0;
    String since = await _db.getSyncMeta(_metaLastPull) ?? '';

    while (true) {
      final payload = <String, dynamic>{
        'action': 'pull_delta',
        'since': since,
        'limit': pageSize,
        if (zoneCode != null && zoneCode.isNotEmpty) 'zone_code': zoneCode,
        if (_apiKey != null && _apiKey.isNotEmpty) 'api_key': _apiKey,
      };

      final data = await _postJson(payload);
      if (data['ok'] != true) {
        throw StateError('pull_delta failed: ${data['error'] ?? 'UNKNOWN'}');
      }

      final records = (data['records'] as List?) ?? const [];
      final companions = <HousePinsCompanion>[];

      for (final raw in records) {
        if (raw is! Map) continue;
        final rec = Map<String, dynamic>.from(raw);
        final id = rec['id']?.toString().trim() ?? '';
        if (id.isEmpty) continue;

        final existing = await _db.getPinById(id);
        // Never silently overwrite local un-synced edits or unresolved conflicts.
        if (existing != null &&
            (existing.syncStatus == 'PENDING' || existing.syncStatus == 'CONFLICT')) {
          continue;
        }

        final companion = _serverRecordToCompanion(rec);
        if (companion != null) {
          companions.add(companion);
        }
      }

      if (companions.isNotEmpty) {
        await _db.upsertPinsBatch(companions);
        totalPulled += companions.length;
      }

      final nextCursor = data['next_cursor']?.toString() ?? '';
      final cursorAdvanced = nextCursor.isNotEmpty && nextCursor != since;
      if (cursorAdvanced) {
        since = nextCursor;
        await _db.setSyncMeta(_metaLastPull, since);
      }

      final hasMore = data['has_more'] == true;
      // Also stop when the server keeps saying 'has_more' but the cursor is
      // not advancing, to avoid an infinite loop hammering the endpoint.
      if (!hasMore || records.isEmpty || !cursorAdvanced) break;
    }

    return totalPulled;
  }

  /// Opt-in photo upload queue (runs strictly sequentially: concurrency = 1).
  Future<int> uploadPendingPhotos({List<String>? errors}) async {
    final deviceId = await getOrCreateDeviceId();
    final pending = await _db.getPendingPhotoPins(limit: 10);
    int uploaded = 0;

    for (final pin in pending) {
      final path = pin.photoPath;
      if (path == null || path.isEmpty) continue;
      final file = File(path);
      if (!await file.exists()) continue;

      final bytes = await file.readAsBytes();
      final base64Data = base64Encode(bytes);
      final key = 'photo_${deviceId}_${pin.id}_v${pin.version}';

      final payload = <String, dynamic>{
        'action': 'upload_photo',
        'pin_id': pin.id,
        'base_version': pin.version,
        'device_id': deviceId,
        'idempotency_key': key,
        'file_name': p.basename(path),
        'mime_type': 'image/jpeg',
        'base64_data': base64Data,
        if (_apiKey != null && _apiKey.isNotEmpty) 'api_key': _apiKey,
      };

      final data = await _postJson(payload);
      if (data['ok'] == true && data['status'] == 'APPLIED') {
        final driveId = data['photo_drive_id']?.toString();
        final serverVersion = (data['server_version'] as num?)?.toInt();
        await (_db.update(_db.housePins)..where((t) => t.id.equals(pin.id))).write(
          HousePinsCompanion(
            photoDriveId: Value(driveId),
            version: serverVersion != null ? Value(serverVersion) : const Value.absent(),
            updatedAt: Value(DateTime.now().toUtc()),
          ),
        );
        uploaded++;
      } else {
        errors?.add('photo ${pin.id}: ${data['reason'] ?? data['error'] ?? 'FAILED'}');
        if (data['reason'] == 'PHOTO_SYNC_DISABLED') {
          break;
        }
      }
    }

    return uploaded;
  }

  /// Resolves a conflicted pin either by accepting the server copy or by
  /// force-pushing the local version on the next sync.
  Future<void> resolveConflict(
    String pinId, {
    required bool keepServer,
    Map<String, dynamic>? serverRecord,
  }) async {
    if (keepServer && serverRecord != null) {
      final comp = _serverRecordToCompanion(serverRecord);
      if (comp != null) {
        await _db.upsertPin(comp);
      }
      return;
    }

    final deviceId = await getOrCreateDeviceId();
    final local = await _db.getPinById(pinId);
    if (local == null) return;

    final payload = <String, dynamic>{
      'action': 'sync_batch',
      'batch_id': _uuid.v4(),
      'device_id': deviceId,
      'items': [
        {
          'idempotency_key': 'force_${deviceId}_${local.id}_${DateTime.now().millisecondsSinceEpoch}',
          'base_version': local.version,
          'force_overwrite': true,
          'record': _pinToPayload(local),
        }
      ],
      if (_apiKey != null && _apiKey.isNotEmpty) 'api_key': _apiKey,
    };

    final data = await _postJson(payload);
    final results = (data['results'] as List?) ?? const [];
    if (results.isNotEmpty && results.first is Map) {
      final first = Map<String, dynamic>.from(results.first as Map);
      if (first['status'] == 'APPLIED') {
        final serverVersion = (first['server_version'] as num?)?.toInt();
        await (_db.update(_db.housePins)..where((t) => t.id.equals(pinId))).write(
          HousePinsCompanion(
            version: serverVersion != null ? Value(serverVersion) : const Value.absent(),
            syncStatus: const Value('SYNCED'),
            updatedAt: Value(DateTime.now().toUtc()),
          ),
        );
      }
    }
  }

  Future<Map<String, dynamic>> _postJson(Map<String, dynamic> body) async {
    var response = await _dio.post<dynamic>(
      _webAppUrl,
      data: jsonEncode(body),
      options: Options(
        responseType: ResponseType.plain,
        followRedirects: false,
        validateStatus: (status) => status != null && status < 400,
      ),
    );

    // Google Apps Script Web App responds to POST with HTTP 302 redirecting to
    // script.googleusercontent.com, which must be fetched via GET.
    var redirects = 0;
    while (response.statusCode != null &&
        (response.statusCode == 301 ||
            response.statusCode == 302 ||
            response.statusCode == 303 ||
            response.statusCode == 307 ||
            response.statusCode == 308) &&
        redirects < 5) {
      final location = response.headers.value(HttpHeaders.locationHeader);
      if (location == null || location.isEmpty) break;
      final nextUrl = Uri.parse(_webAppUrl).resolve(location).toString();
      response = await _dio.get<dynamic>(
        nextUrl,
        options: Options(
          responseType: ResponseType.plain,
          followRedirects: false,
          validateStatus: (status) => status != null && status < 400,
        ),
      );
      redirects++;
    }

    final raw = response.data;
    if (raw is Map<String, dynamic>) return raw;
    if (raw is String && raw.isNotEmpty) {
      final trimmed = raw.trim();
      if (trimmed.startsWith('{')) {
        final decoded = jsonDecode(trimmed);
        if (decoded is Map<String, dynamic>) return decoded;
      }
    }
    throw FormatException('Unexpected Apps Script response (HTTP ${response.statusCode})');
  }

  Map<String, dynamic> _pinToPayload(HousePin pin) {
    final split = parseRoadAndSoi(pin.roadOrSoi);
    return {
      'id': pin.id,
      'version': pin.version,
      'house_no': pin.houseNo,
      'moo': pin.moo,
      'soi': split.soi,
      'road': split.road,
      'subdistrict': pin.subdistrict,
      'district': pin.district,
      'province': pin.province,
      'zone_code': pin.zoneCode ?? '',
      'ref_code': pin.refCode ?? '',
      'lat': pin.lat,
      'lng': pin.lng,
      'gps_accuracy': pin.gpsAccuracy,
      'visit_status': pin.visitStatus,
      'recipient_name': pin.recipientName,
      'recipient_role': pin.recipientRole,
      'assignee': pin.assignee,
      'note': pin.note,
      'photo_drive_id': pin.photoDriveId ?? '',
      'deleted_at': pin.deletedAt?.toUtc().toIso8601String() ?? '',
      'updated_at': pin.updatedAt.toUtc().toIso8601String(),
    };
  }

  HousePinsCompanion? _serverRecordToCompanion(Map<String, dynamic> rec) {
    final id = rec['id']?.toString().trim() ?? '';
    final lat = _toDouble(rec['lat']);
    final lng = _toDouble(rec['lng']);
    if (id.isEmpty || lat == null || lng == null) return null;

    final deletedRaw = rec['deleted_at']?.toString().trim() ?? '';
    final updatedRaw = rec['updated_at']?.toString().trim() ?? '';
    final zoneRaw = rec['zone_code']?.toString().trim() ?? '';
    final refRaw = rec['ref_code']?.toString().trim() ?? '';
    final photoDriveRaw = rec['photo_drive_id']?.toString().trim() ?? '';
    final soiRaw = rec['soi']?.toString().trim() ?? '';
    final roadRaw = rec['road']?.toString().trim() ?? '';
    final combinedRoadOrSoi = (soiRaw.isNotEmpty || roadRaw.isNotEmpty)
        ? combineRoadAndSoi(soiRaw, roadRaw)
        : (rec['road_or_soi']?.toString() ?? '');

    return HousePinsCompanion(
      id: Value(id),
      version: Value(_toInt(rec['version']) ?? 1),
      houseNo: Value(rec['house_no']?.toString() ?? ''),
      moo: Value(rec['moo']?.toString() ?? ''),
      roadOrSoi: Value(combinedRoadOrSoi),
      subdistrict: Value(rec['subdistrict']?.toString() ?? ''),
      district: Value(rec['district']?.toString() ?? ''),
      province: Value(
        (rec['province']?.toString().trim().isNotEmpty ?? false)
            ? rec['province'].toString().trim()
            : 'ขอนแก่น',
      ),
      zoneCode: Value(zoneRaw.isEmpty ? null : zoneRaw),
      refCode: Value(refRaw.isEmpty ? null : refRaw),
      lat: Value(lat),
      lng: Value(lng),
      gpsAccuracy: Value(_toDouble(rec['gps_accuracy'])),
      visitStatus: Value(
        (rec['visit_status']?.toString().trim().isNotEmpty ?? false)
            ? rec['visit_status'].toString().trim()
            : 'PENDING_VISIT',
      ),
      recipientName: Value(rec['recipient_name']?.toString().trim() ?? ''),
      recipientRole: Value(rec['recipient_role']?.toString().trim() ?? ''),
      assignee: Value(rec['assignee']?.toString().trim() ?? ''),
      note: Value(rec['note']?.toString() ?? ''),
      photoDriveId: Value(photoDriveRaw.isEmpty ? null : photoDriveRaw),
      syncStatus: const Value('SYNCED'),
      deletedAt: Value(deletedRaw.isEmpty ? null : DateTime.tryParse(deletedRaw)),
      updatedAt: Value(DateTime.tryParse(updatedRaw) ?? DateTime.now().toUtc()),
    );
  }

  double? _toDouble(dynamic v) {
    if (v is num) return v.toDouble();
    if (v is String && v.trim().isNotEmpty) return double.tryParse(v.trim());
    return null;
  }

  int? _toInt(dynamic v) {
    if (v is num) return v.toInt();
    if (v is String && v.trim().isNotEmpty) return int.tryParse(v.trim());
    return null;
  }
}
