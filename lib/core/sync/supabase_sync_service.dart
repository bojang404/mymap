import 'dart:convert';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:dio/dio.dart';
import 'package:drift/drift.dart';

import '../db/app_database.dart';
import 'sync_service.dart';

/// Bidirectional Supabase Sync Service bridging MyMap (Flutter Android)
/// and Court Pin Map (Web/PWA) via the shared `public.delivery_records` table.
class SupabaseSyncService {
  SupabaseSyncService({
    required AppDatabase db,
    required String supabaseUrl,
    required String supabaseAnonKey,
    Dio? dio,
    Connectivity? connectivity,
  })  : _db = db,
        _supabaseUrl = supabaseUrl.trim().replaceAll(RegExp(r'/+$'), ''),
        _anonKey = supabaseAnonKey.trim(),
        _connectivity = connectivity ?? Connectivity(),
        _dio = dio ??
            Dio(
              BaseOptions(
                connectTimeout: const Duration(seconds: 15),
                receiveTimeout: const Duration(seconds: 30),
              ),
            );

  static const String defaultSupabaseUrl = 'https://tkgwyodlexminnapcatj.supabase.co';
  static const String metaSupabaseUrl = 'sync_supabase_url';
  static const String metaSupabaseKey = 'sync_supabase_anon_key';
  static const String metaLastSupabaseSync = 'last_supabase_sync';

  static final RegExp _uuidRegex = RegExp(
    r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
  );

  final AppDatabase _db;
  final String _supabaseUrl;
  final String _anonKey;
  final Dio _dio;
  final Connectivity _connectivity;

  bool get isConfigured => _supabaseUrl.startsWith('http') && _anonKey.isNotEmpty;

  Map<String, String> get _headers => {
        'apikey': _anonKey,
        if (_anonKey.isNotEmpty && !_anonKey.startsWith('sb_publishable_'))
          'Authorization': 'Bearer $_anonKey',
        'Content-Type': 'application/json',
      };

  Future<bool> _isOffline() async {
    final results = await _connectivity.checkConnectivity();
    return results.every((r) => r == ConnectivityResult.none);
  }

  /// Quick health check against `public.delivery_records`
  Future<({bool ok, String message})> testConnection() async {
    if (!isConfigured) {
      return (ok: false, message: 'กรุณากรอก Supabase URL และ Publishable Key ก่อน');
    }
    try {
      final res = await _dio.get<dynamic>(
        '$_supabaseUrl/rest/v1/delivery_records?select=id&limit=1',
        options: Options(headers: _headers),
      );
      if (res.statusCode == 200) {
        return (ok: true, message: 'เชื่อมต่อ Supabase Court Pin Map สำเร็จ');
      }
      return (ok: false, message: 'HTTP ${res.statusCode}');
    } catch (e) {
      return (ok: false, message: 'เชื่อมต่อไม่สำเร็จ: $e');
    }
  }

  /// Bidirectional sync:
  /// 1) Push locally modified `PENDING` HousePins up to `delivery_records`
  /// 2) Pull latest `delivery_records` from Supabase (filtered by [officerFilter] if provided)
  Future<SyncSummary> syncNow({
    String officerFilter = '',
    bool enablePhotoSync = false,
  }) async {
    if (!isConfigured) {
      return const SyncSummary(
        pushedCount: 0,
        pulledCount: 0,
        photosUploaded: 0,
        conflicts: [],
        errors: ['ยังไม่ได้ตั้งค่า Supabase URL / Publishable Key'],
        offline: false,
      );
    }
    if (await _isOffline()) {
      return const SyncSummary(
        pushedCount: 0,
        pulledCount: 0,
        photosUploaded: 0,
        conflicts: [],
        errors: [],
        offline: true,
      );
    }

    var pushed = 0;
    var pulled = 0;
    var photosUploaded = 0;
    final errors = <String>[];

    // 1. Push local PENDING pins -> Supabase `delivery_records`
    final pendingPins = await _db.getPendingSyncPins(limit: 100);
    for (final pin in pendingPins) {
      if (pin.deletedAt != null) continue;
      try {
        String imageUrl = pin.photoDriveId?.trim() ?? '';
        if (enablePhotoSync &&
            imageUrl.isEmpty &&
            pin.photoPath != null &&
            pin.photoPath!.isNotEmpty) {
          final f = File(pin.photoPath!);
          if (await f.exists()) {
            final bytes = await f.readAsBytes();
            if (bytes.length <= 250 * 1024) {
              imageUrl = 'data:image/jpeg;base64,${base64Encode(bytes)}';
              photosUploaded++;
            }
          }
        }
        if (imageUrl.isEmpty) imageUrl = 'ไม่มีรูปภาพ';

        final payload = _pinToSupabaseRow(pin, imageUrl: imageUrl);
        final isUuid = _uuidRegex.hasMatch(pin.id);

        if (isUuid) {
          payload['id'] = pin.id;
          await _dio.post<dynamic>(
            '$_supabaseUrl/rest/v1/delivery_records?on_conflict=id',
            data: jsonEncode(payload),
            options: Options(
              headers: {
                ..._headers,
                'Prefer': 'resolution=merge-duplicates,return=minimal',
              },
            ),
          );
        } else {
          await _dio.post<dynamic>(
            '$_supabaseUrl/rest/v1/delivery_records',
            data: jsonEncode(payload),
            options: Options(
              headers: {
                ..._headers,
                'Prefer': 'return=minimal',
              },
            ),
          );
        }

        await (_db.update(_db.housePins)..where((t) => t.id.equals(pin.id))).write(
          HousePinsCompanion(
            syncStatus: const Value('SYNCED'),
            photoDriveId: imageUrl != 'ไม่มีรูปภาพ'
                ? Value(imageUrl)
                : Value(pin.photoDriveId),
          ),
        );
        pushed++;
      } catch (e) {
        errors.add('ส่งหมุด ${pin.houseNo}: $e');
      }
    }

    // 2. Pull `delivery_records` from Supabase -> MyMap SQLite `house_pins`
    try {
      final queryParams = <String, String>{
        'select':
            'id,timestamp_th,black_case_number,red_case_number,party_name,party_role,document_type,delivery_status,lat,lng,house_no,moo,village_name,soi,road,subdistrict,district,province,note,officer_name,image_url,updated_at',
        'order': 'updated_at.desc',
        'limit': '300',
      };
      final cleanOfficer = officerFilter.trim();
      if (cleanOfficer.isNotEmpty) {
        queryParams['officer_name'] = 'eq.$cleanOfficer';
      }

      final uri = Uri.parse('$_supabaseUrl/rest/v1/delivery_records')
          .replace(queryParameters: queryParams);
      final res = await _dio.get<dynamic>(
        uri.toString(),
        options: Options(headers: _headers),
      );

      final rows = (res.data is List) ? res.data as List : const [];
      final toUpsert = <HousePinsCompanion>[];

      for (final raw in rows) {
        if (raw is! Map) continue;
        final id = (raw['id'] ?? '').toString().trim();
        final lat = (raw['lat'] as num?)?.toDouble();
        final lng = (raw['lng'] as num?)?.toDouble();
        if (id.isEmpty || lat == null || lng == null || lat == 0 || lng == 0) {
          continue;
        }

        // Preserve any local PENDING edits so unsynced field work is never overwritten
        final existing = await _db.getPinById(id);
        if (existing != null && existing.syncStatus == 'PENDING') {
          continue;
        }

        final road = (raw['road'] ?? '').toString().trim();
        final soi = (raw['soi'] ?? '').toString().trim();
        final village = (raw['village_name'] ?? '').toString().trim();
        final roadOrSoi = [
          if (village.isNotEmpty) village,
          if (soi.isNotEmpty) 'ซ.$soi',
          if (road.isNotEmpty) 'ถ.$road',
        ].join(' ').trim();

        final blackNo = (raw['black_case_number'] ?? '').toString().trim();
        final redNo = (raw['red_case_number'] ?? '').toString().trim();
        final refCode = [
          if (blackNo.isNotEmpty) blackNo,
          if (redNo.isNotEmpty) 'แดง:$redNo',
        ].join(' / ');

        final imgUrl = (raw['image_url'] ?? '').toString().trim();
        final updatedAt =
            DateTime.tryParse((raw['updated_at'] ?? '').toString()) ??
                DateTime.now();

        toUpsert.add(
          HousePinsCompanion.insert(
            id: id,
            houseNo: (raw['house_no'] ?? '').toString().trim().isNotEmpty
                ? (raw['house_no'] ?? '').toString().trim()
                : (raw['party_name'] ?? '-').toString().trim(),
            moo: Value((raw['moo'] ?? '').toString().trim()),
            roadOrSoi: Value(roadOrSoi),
            subdistrict: Value((raw['subdistrict'] ?? '').toString().trim()),
            district: Value((raw['district'] ?? '').toString().trim()),
            province: Value(
              (raw['province'] ?? '').toString().trim().isNotEmpty
                  ? (raw['province'] ?? '').toString().trim()
                  : 'ขอนแก่น',
            ),
            refCode: Value(refCode.isNotEmpty ? refCode : null),
            lat: lat,
            lng: lng,
            visitStatus: Value(
              _mapCourtStatusToMyMap((raw['delivery_status'] ?? '').toString()),
            ),
            note: Value((raw['note'] ?? '').toString().trim()),
            photoDriveId: Value(
              (imgUrl.isNotEmpty && imgUrl != 'ไม่มีรูปภาพ') ? imgUrl : null,
            ),
            assignee: Value((raw['officer_name'] ?? '').toString().trim()),
            recipientName: Value((raw['party_name'] ?? '').toString().trim()),
            recipientRole: Value((raw['party_role'] ?? '').toString().trim()),
            syncStatus: const Value('SYNCED'),
            updatedAt: updatedAt,
          ),
        );
      }

      if (toUpsert.isNotEmpty) {
        await _db.upsertPinsBatch(toUpsert);
        pulled = toUpsert.length;
      }

      await _db.setSyncMeta(
        metaLastSupabaseSync,
        DateTime.now().toIso8601String(),
      );
    } catch (e) {
      errors.add('ดึงข้อมูลจาก Supabase: $e');
    }

    return SyncSummary(
      pushedCount: pushed,
      pulledCount: pulled,
      photosUploaded: photosUploaded,
      conflicts: const [],
      errors: errors,
      offline: false,
    );
  }

  static String _mapCourtStatusToMyMap(String deliveryStatus) {
    if (deliveryStatus.contains('รอส่งหมาย')) return 'PENDING_VISIT';
    if (deliveryStatus.contains('ส่งไม่ได้')) return 'NOT_FOUND';
    if (deliveryStatus.contains('ปิดหมาย') || deliveryStatus.contains('ส่งได้')) {
      return 'VISITED';
    }
    return 'PENDING_VISIT';
  }

  static String _mapMyMapStatusToCourt(String visitStatus, String note) {
    switch (visitStatus) {
      case 'PENDING_VISIT':
        return 'รอส่งหมาย (นำเข้า)';
      case 'NOT_FOUND':
        return note.contains('ย้ายออก')
            ? 'ส่งไม่ได้ (ย้ายออก)'
            : 'ส่งไม่ได้ (ไม่พบบ้านเลขที่)';
      case 'VISITED':
        return note.contains('รับหมาย')
            ? 'ส่งได้ (รับหมายไว้)'
            : 'ปิดหมาย';
      default:
        return 'ปิดหมาย';
    }
  }

  static String _formatThaiNow() {
    final d = DateTime.now();
    final dd = d.day.toString().padLeft(2, '0');
    final mm = d.month.toString().padLeft(2, '0');
    final yyyy = d.year + 543;
    final hh = d.hour.toString().padLeft(2, '0');
    final mi = d.minute.toString().padLeft(2, '0');
    final ss = d.second.toString().padLeft(2, '0');
    return '$dd/$mm/$yyyy $hh:$mi:$ss';
  }

  static Map<String, dynamic> _pinToSupabaseRow(
    HousePin pin, {
    required String imageUrl,
  }) {
    final latStr = pin.lat.toStringAsFixed(6);
    final lngStr = pin.lng.toStringAsFixed(6);
    return {
      'timestamp_th': _formatThaiNow(),
      'black_case_number': (pin.refCode ?? '').split('/').first.trim(),
      'party_name': pin.recipientName.trim().isNotEmpty
          ? pin.recipientName.trim()
          : pin.houseNo.trim(),
      'party_role': pin.recipientRole.trim().isNotEmpty
          ? pin.recipientRole.trim()
          : 'จำเลยที่ 1',
      'document_type': 'หมายเรียกและสำเนาคำฟ้อง',
      'delivery_status': _mapMyMapStatusToCourt(pin.visitStatus, pin.note),
      'lat': pin.lat,
      'lng': pin.lng,
      'coords': '$latStr, $lngStr',
      'map_link': 'https://www.google.com/maps?q=$latStr,$lngStr',
      'house_no': pin.houseNo.trim(),
      'moo': pin.moo.trim(),
      'road': pin.roadOrSoi.trim(),
      'subdistrict': pin.subdistrict.trim(),
      'district': pin.district.trim(),
      'province': pin.province.trim().isNotEmpty ? pin.province.trim() : 'ขอนแก่น',
      'note': pin.note.trim(),
      'officer_name': pin.assignee.trim().isNotEmpty
          ? pin.assignee.trim()
          : 'ไม่ระบุเจ้าหน้าที่',
      'image_url': imageUrl,
      'updated_at': pin.updatedAt.toIso8601String(),
    };
  }
}
