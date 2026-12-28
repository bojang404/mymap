import 'dart:convert';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:dio/dio.dart';
import 'package:drift/drift.dart';

import '../court/village_leader_store.dart';
import '../db/app_database.dart';
import '../io/thai_address_parser.dart';
import '../routing/mission_queue_service.dart';
import 'sync_service.dart';

/// Bidirectional Supabase Sync Service bridging MyMap (Flutter Android)
/// and Court Pin Map (Web/PWA) via shared `public.delivery_records` and
/// `public.village_overrides` tables.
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
  static const String metaFilterByOfficer = 'sync_supabase_filter_by_officer';
  static const String metaPrimaryBackend = 'sync_primary_backend'; // 'supabase' | 'sheets'

  static const int maxInlinePhotoBytes = 600 * 1024;

  static final RegExp _uuidRegex = RegExp(
    r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
  );

  final AppDatabase _db;
  final String _supabaseUrl;
  final String _anonKey;
  final Dio _dio;
  final Connectivity _connectivity;

  /// Process-wide single-flight lock so concurrent sync triggers (e.g. post-checkin
  /// + reconnect auto-sync + manual tap) coalesce onto one active cycle instead of racing.
  static Future<SyncSummary>? _activeSyncFuture;

  bool get isSyncing => _activeSyncFuture != null;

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
        return (ok: true, message: 'เชื่อมต่อ Supabase Court Pin Map สำเร็จ ✓');
      }
      return (ok: false, message: 'HTTP ${res.statusCode}');
    } catch (e) {
      return (ok: false, message: 'เชื่อมต่อไม่สำเร็จ: $e');
    }
  }

  /// Fetches active court officers from Supabase `rpc/list_officers`
  /// (safe public RPC that never exposes `pin_hash`), falling back to distinct
  /// `officer_name` values in `delivery_records` if the RPC is unavailable.
  Future<List<({String officerName, String deliveryArea, String role})>> fetchOfficers() async {
    if (!isConfigured) return const [];
    try {
      final res = await _dio.post<dynamic>(
        '$_supabaseUrl/rest/v1/rpc/list_officers',
        data: '{}',
        options: Options(headers: _headers),
      );
      if (res.data is List) {
        final out = <({String officerName, String deliveryArea, String role})>[];
        for (final item in res.data as List) {
          if (item is! Map) continue;
          final name = (item['officerName'] ?? item['officer_name'] ?? '').toString().trim();
          if (name.isEmpty) continue;
          out.add((
            officerName: name,
            deliveryArea: (item['deliveryArea'] ?? item['delivery_area'] ?? '').toString().trim(),
            role: (item['role'] ?? 'officer').toString().trim(),
          ));
        }
        if (out.isNotEmpty) return out;
      }
    } catch (_) {
      // Fall through to distinct officer_name scan
    }

    try {
      final res = await _dio.get<dynamic>(
        '$_supabaseUrl/rest/v1/delivery_records?select=officer_name&limit=300',
        options: Options(headers: _headers),
      );
      if (res.data is List) {
        final names = <String>{};
        for (final item in res.data as List) {
          if (item is! Map) continue;
          final n = (item['officer_name'] ?? '').toString().trim();
          if (n.isNotEmpty && n != 'ไม่ระบุเจ้าหน้าที่') names.add(n);
        }
        final sorted = names.toList()..sort();
        return sorted
            .map((n) => (officerName: n, deliveryArea: '', role: 'officer'))
            .toList(growable: false);
      }
    } catch (_) {}
    return const [];
  }

  /// Splits `refCode` formatted as `"ผบE 999/2569 / แดง:ผบE 45/2569"` into
  /// `(blackCase, redCase)` without cutting the Buddhist year after `/`.
  static ({String blackCase, String redCase}) splitCaseNumbers(String? refCode) {
    final raw = (refCode ?? '').trim();
    if (raw.isEmpty) return (blackCase: '', redCase: '');
    final redIdx = raw.indexOf('แดง:');
    if (redIdx == -1) {
      return (blackCase: raw, redCase: '');
    }
    final before = raw.substring(0, redIdx).replaceAll(RegExp(r'[/|\s]+$'), '').trim();
    final after = raw.substring(redIdx + 'แดง:'.length).trim();
    return (blackCase: before, redCase: after);
  }

  /// Extracts `document_type` from the leading pipe segment of `note` if present.
  static String extractDocType(String note) {
    final t = note.trim();
    if (t.isEmpty) return 'หมายเรียกและสำเนาคำฟ้อง';
    final first = t.split('|').first.trim();
    if (first.contains('หมาย') || first.contains('คำบังคับ') || first.contains('คำสั่ง')) {
      return first;
    }
    return 'หมายเรียกและสำเนาคำฟ้อง';
  }

  /// Bidirectional sync:
  /// 1) Push locally modified `PENDING` HousePins (including deletes) to `delivery_records`
  /// 2) Pull latest `delivery_records` from Supabase into `house_pins`
  /// 3) Pull shared `village_overrides` from Supabase into `place_landmarks`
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
    final inFlight = _activeSyncFuture;
    if (inFlight != null) {
      return inFlight;
    }

    final future = _runSyncCycle(officerFilter, enablePhotoSync);
    _activeSyncFuture = future;
    try {
      return await future;
    } finally {
      if (identical(_activeSyncFuture, future)) {
        _activeSyncFuture = null;
      }
    }
  }

  /// Push + pull cycle body; guarded by [syncNow] against re-entrance.
  Future<SyncSummary> _runSyncCycle(String officerFilter, bool enablePhotoSync) async {
    var pushed = 0;
    var pulled = 0;
    var photosUploaded = 0;
    final errors = <String>[];

    // 1. Push local PENDING pins (upsert active + delete soft-deleted)
    final pendingPins = await _db.getPendingSyncPins(limit: 150);
    for (final pin in pendingPins) {
      final isUuid = _uuidRegex.hasMatch(pin.id);

      if (pin.deletedAt != null) {
        if (isUuid) {
          try {
            await _dio.delete<dynamic>(
              '$_supabaseUrl/rest/v1/delivery_records',
              queryParameters: {'id': 'eq.${pin.id}'},
              options: Options(headers: _headers),
            );
            await (_db.update(_db.housePins)..where((t) => t.id.equals(pin.id))).write(
              const HousePinsCompanion(syncStatus: Value('SYNCED')),
            );
            pushed++;
          } catch (e) {
            errors.add('ลบหมุด ${pin.houseNo}: $e');
          }
        } else {
          await (_db.update(_db.housePins)..where((t) => t.id.equals(pin.id))).write(
            const HousePinsCompanion(syncStatus: Value('SYNCED')),
          );
        }
        continue;
      }

      try {
        String? imageUrl = (pin.photoDriveId != null &&
                pin.photoDriveId!.trim().isNotEmpty &&
                pin.photoDriveId!.trim() != 'ไม่มีรูปภาพ')
            ? pin.photoDriveId!.trim()
            : null;

        if (enablePhotoSync &&
            imageUrl == null &&
            pin.photoPath != null &&
            pin.photoPath!.isNotEmpty) {
          final f = File(pin.photoPath!);
          if (await f.exists()) {
            final bytes = await f.readAsBytes();
            if (bytes.length <= maxInlinePhotoBytes) {
              imageUrl = 'data:image/jpeg;base64,${base64Encode(bytes)}';
              photosUploaded++;
            }
          }
        }

        // Photo 2 (image_url_2: closing notice / house sign photo)
        String? imageUrl2 = await CourtPinMetaStore.getPhoto2RemoteUrl(_db, pin.id);
        if (enablePhotoSync && imageUrl2 == null) {
          final photo2Path = await CourtPinMetaStore.getPhoto2Path(_db, pin.id);
          if (photo2Path != null && photo2Path.isNotEmpty) {
            final f2 = File(photo2Path);
            if (await f2.exists()) {
              final bytes2 = await f2.readAsBytes();
              if (bytes2.length <= maxInlinePhotoBytes) {
                imageUrl2 = 'data:image/jpeg;base64,${base64Encode(bytes2)}';
                photosUploaded++;
              }
            }
          }
        }

        final payload = _pinToSupabaseRow(
          pin,
          imageUrl: imageUrl,
          imageUrl2: imageUrl2,
        );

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
            photoDriveId: imageUrl != null ? Value(imageUrl) : Value(pin.photoDriveId),
          ),
        );
        if (imageUrl2 != null && imageUrl2.isNotEmpty) {
          await CourtPinMetaStore.setPhoto2RemoteUrl(_db, pin.id, imageUrl2);
        }
        pushed++;
      } catch (e) {
        errors.add('ส่งหมุด ${pin.houseNo}: $e');
      }
    }

    // 2. Pull `delivery_records` from Supabase -> MyMap SQLite `house_pins`
    try {
      final queryParams = <String, String>{
        'select':
            'id,timestamp_th,black_case_number,red_case_number,due_date,party_name,party_role,document_type,delivery_status,lat,lng,house_no,moo,village_name,soi,road,subdistrict,district,province,note,officer_name,image_url,image_url_2,updated_at',
        'order': 'updated_at.desc',
        'limit': '300',
      };
      final cleanOfficer = officerFilter.trim();
      if (cleanOfficer.isNotEmpty) {
        queryParams['officer_name'] = 'ilike.*$cleanOfficer*';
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

        // Never overwrite local unsynced field edits or unresolved conflicts
        // (same protection as pullDelta in sync_service.dart).
        final existing = await _db.getPinById(id);
        if (existing != null &&
            (existing.syncStatus == 'PENDING' || existing.syncStatus == 'CONFLICT')) {
          continue;
        }

        final road = (raw['road'] ?? '').toString().trim();
        final soi = (raw['soi'] ?? '').toString().trim();
        final roadOrSoi = combineRoadAndSoi(soi == '-' ? '' : soi, road == '-' ? '' : road);

        final blackNo = (raw['black_case_number'] ?? '').toString().trim();
        final redNo = (raw['red_case_number'] ?? '').toString().trim();
        final refCode = [
          if (blackNo.isNotEmpty) blackNo,
          if (redNo.isNotEmpty) 'แดง:$redNo',
        ].join(' / ');

        final docType = (raw['document_type'] ?? '').toString().trim();
        final dueDate = (raw['due_date'] ?? '').toString().trim();
        final rawNote = (raw['note'] ?? '').toString().trim();
        final noteParts = <String>[
          if (docType.isNotEmpty && !rawNote.contains(docType)) docType,
          if (dueDate.isNotEmpty && !rawNote.contains(dueDate)) 'นัด/ครบกำหนด: $dueDate',
          if (rawNote.isNotEmpty) rawNote,
        ];

        final imgUrl = (raw['image_url'] ?? '').toString().trim();
        final imgUrl2 = (raw['image_url_2'] ?? '').toString().trim();
        if (imgUrl2.isNotEmpty && imgUrl2 != 'ไม่มีรูปภาพ') {
          await CourtPinMetaStore.setPhoto2RemoteUrl(_db, id, imgUrl2);
        }
        final updatedAt =
            DateTime.tryParse((raw['updated_at'] ?? '').toString()) ?? DateTime.now().toUtc();

        toUpsert.add(
          HousePinsCompanion.insert(
            id: id,
            houseNo: (raw['house_no'] ?? '').toString().trim().isNotEmpty
                ? (raw['house_no'] ?? '').toString().trim()
                : (raw['party_name'] ?? '-').toString().trim(),
            moo: Value(_cleanDash((raw['moo'] ?? '').toString())),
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
            note: Value(noteParts.join(' | ')),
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

      // 3. Best-effort pull of shared `village_overrides` into `place_landmarks`
      await _pullVillageOverrides();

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

  /// Pulls shared court-maintained `public.village_overrides` into local
  /// `place_landmarks` and persists village leader phone contacts offline.
  Future<int> _pullVillageOverrides() async {
    try {
      final res = await _dio.get<dynamic>(
        '$_supabaseUrl/rest/v1/village_overrides?select=id,a,t,m,moo,soi,road,leaders,lat,lon,type,deleted&deleted=eq.false&limit=500',
        options: Options(headers: _headers),
      );
      if (res.data is! List) return 0;
      final rows = res.data as List;
      final entries = <PlaceLandmarksCompanion>[];
      final leadersByKey = <String, List<VillageLeaderContact>>{};
      for (final raw in rows) {
        if (raw is! Map) continue;
        final id = (raw['id'] ?? '').toString().trim();
        final lat = (raw['lat'] as num?)?.toDouble();
        final lon = (raw['lon'] as num?)?.toDouble();
        final name = (raw['m'] ?? '').toString().trim();
        if (id.isEmpty || name.isEmpty) continue;
        final a = (raw['a'] ?? '').toString().trim();
        final t = (raw['t'] ?? '').toString().trim();
        final moo = _cleanDash((raw['moo'] ?? '').toString());
        final soi = _cleanDash((raw['soi'] ?? '').toString());
        final road = _cleanDash((raw['road'] ?? '').toString());
        final fullLabel = [
          name,
          if (moo.isNotEmpty && !name.contains('หมู่')) 'หมู่ $moo',
          if (t.isNotEmpty && !name.contains(t)) 'ต.$t',
          if (a.isNotEmpty && !name.contains(a)) 'อ.$a',
        ].join(' ');

        final rawLeaders = raw['leaders'];
        if (rawLeaders is List && rawLeaders.isNotEmpty) {
          final contacts = <VillageLeaderContact>[];
          for (final l in rawLeaders) {
            if (l is! Map) continue;
            final lName = (l['name'] ?? '').toString().trim();
            final lRole = (l['role'] ?? l['title'] ?? 'ผู้นำหมู่บ้าน').toString().trim();
            final lPhone = (l['phone'] ?? l['tel'] ?? '').toString().trim();
            if (lName.isEmpty && lPhone.isEmpty) continue;
            contacts.add(
              VillageLeaderContact(
                name: lName,
                role: lRole.isEmpty ? 'ผู้นำหมู่บ้าน' : lRole,
                phone: lPhone,
                villageLabel: fullLabel,
              ),
            );
          }
          if (contacts.isNotEmpty) {
            final key = CourtPinMetaStore.buildLeaderKey(
              district: a,
              subdistrict: t,
              moo: moo,
            );
            leadersByKey[key] = contacts;
          }
        }

        if (lat == null || lon == null) continue;
        final typeRaw = (raw['type'] ?? '').toString();
        final placeType = typeRaw.contains('ราชการ') ? 'government' : 'village';
        entries.add(
          PlaceLandmarksCompanion.insert(
            id: 'cpm_ov_$id',
            name: fullLabel,
            placeType: Value(placeType),
            soi: Value(soi),
            road: Value(road),
            lat: lat,
            lng: lon,
          ),
        );
      }
      if (leadersByKey.isNotEmpty) {
        await CourtPinMetaStore.saveVillageLeaders(_db, leadersByKey);
      }
      if (entries.isNotEmpty) {
        await _db.seedLandmarksBatch(entries);
      }
      return entries.length;
    } catch (_) {
      // Optional table; ignore if not yet created in Supabase
      return 0;
    }
  }

  /// Syncs with Court Pin Map and builds a ready-to-run `List<MissionStop>`
  /// from all active `PENDING_VISIT` pins (optionally filtered by officer name).
  Future<({SyncSummary sync, List<MissionStop> stops})> syncAndBuildPendingMission({
    String officerFilter = '',
  }) async {
    final summary = await syncNow(officerFilter: officerFilter);
    final allActive = await _db.getAllActivePins();
    final cleanOfficer = officerFilter.trim();
    final pending = allActive.where((p) {
      if (p.visitStatus != 'PENDING_VISIT') return false;
      if (cleanOfficer.isNotEmpty &&
          !p.assignee.trim().toLowerCase().contains(cleanOfficer.toLowerCase())) {
        return false;
      }
      return true;
    }).toList();
    final stops = pending.map(MissionStop.fromHousePin).toList();
    // Sort urgent due dates (overdue -> today -> soon -> upcoming -> none) to the top
    stops.sort((a, b) {
      final da = CourtPinMetaStore.evaluateDueDate(a.dueDate);
      final dbInfo = CourtPinMetaStore.evaluateDueDate(b.dueDate);
      final pa = da?.sortPriority ?? 4;
      final pb = dbInfo?.sortPriority ?? 4;
      if (pa != pb) return pa.compareTo(pb);
      if (da != null && dbInfo != null) {
        return da.daysRemaining.compareTo(dbInfo.daysRemaining);
      }
      return 0;
    });
    return (
      sync: summary,
      stops: stops,
    );
  }

  static String _cleanDash(String raw) {
    final t = raw.trim();
    return (t.isEmpty || t == '-') ? '' : t;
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
    // 1. Respect explicit `[ผลส่ง: ...]` tag recorded by CourtDeliveryCheckInSheet
    final tagMatch = RegExp(r'\[ผลส่ง:\s*([^\]]+)\]').firstMatch(note);
    if (tagMatch != null) {
      final explicit = tagMatch.group(1)!.trim();
      if (explicit.isNotEmpty) return explicit;
    }
    switch (visitStatus) {
      case 'PENDING_VISIT':
        return 'รอส่งหมาย (นำเข้า)';
      case 'NOT_FOUND':
        return note.contains('ย้ายออก')
            ? 'ส่งไม่ได้ (ย้ายออก)'
            : 'ส่งไม่ได้ (ไม่พบบ้านเลขที่)';
      case 'VISITED':
        return note.contains('รับหมาย') ? 'ส่งได้ (รับหมายไว้)' : 'ปิดหมาย';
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
    String? imageUrl,
    String? imageUrl2,
  }) {
    final latStr = pin.lat.toStringAsFixed(6);
    final lngStr = pin.lng.toStringAsFixed(6);
    final cases = splitCaseNumbers(pin.refCode);
    final splitAddr = parseRoadAndSoi(pin.roadOrSoi);
    final docType = extractDocType(pin.note);
    final dueDate = CourtPinMetaStore.extractDueDate(pin.note);

    return {
      'timestamp_th': _formatThaiNow(),
      'black_case_number': cases.blackCase,
      if (cases.redCase.isNotEmpty) 'red_case_number': cases.redCase,
      if (dueDate != null && dueDate.isNotEmpty) 'due_date': dueDate,
      'party_name': pin.recipientName.trim().isNotEmpty
          ? pin.recipientName.trim()
          : pin.houseNo.trim(),
      'party_role': pin.recipientRole.trim().isNotEmpty
          ? pin.recipientRole.trim()
          : 'จำเลยที่ 1',
      'document_type': docType,
      'delivery_status': _mapMyMapStatusToCourt(pin.visitStatus, pin.note),
      'lat': pin.lat,
      'lng': pin.lng,
      'coords': '$latStr, $lngStr',
      'map_link': 'https://www.google.com/maps?q=$latStr,$lngStr',
      'house_no': pin.houseNo.trim(),
      'moo': pin.moo.trim(),
      'soi': splitAddr.soi,
      'road': splitAddr.road,
      'subdistrict': pin.subdistrict.trim(),
      'district': pin.district.trim(),
      'province': pin.province.trim().isNotEmpty ? pin.province.trim() : 'ขอนแก่น',
      'note': pin.note.trim(),
      'officer_name': pin.assignee.trim().isNotEmpty
          ? pin.assignee.trim()
          : 'ไม่ระบุเจ้าหน้าที่',
      // Only send image_url / image_url_2 when a real photo exists so existing Court Pin Map photos are never clobbered
      if (imageUrl != null && imageUrl.isNotEmpty) 'image_url': imageUrl,
      if (imageUrl2 != null && imageUrl2.isNotEmpty) 'image_url_2': imageUrl2,
      'updated_at': pin.updatedAt.toUtc().toIso8601String(),
    };
  }
}
