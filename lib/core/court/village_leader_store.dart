import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../db/app_database.dart';

class VillageLeaderContact {
  const VillageLeaderContact({
    required this.name,
    required this.role,
    required this.phone,
    this.villageLabel = '',
  });

  final String name;
  final String role;
  final String phone;
  final String villageLabel;

  Map<String, dynamic> toJson() => {
        'name': name,
        'role': role,
        'phone': phone,
        'villageLabel': villageLabel,
      };

  factory VillageLeaderContact.fromJson(Map<String, dynamic> json) => VillageLeaderContact(
        name: (json['name'] ?? '').toString().trim(),
        role: (json['role'] ?? json['title'] ?? 'ผู้นำหมู่บ้าน').toString().trim(),
        phone: (json['phone'] ?? json['tel'] ?? '').toString().trim(),
        villageLabel: (json['villageLabel'] ?? '').toString().trim(),
      );
}

enum DueUrgency { overdue, today, soon, upcoming, none }

class DueDateInfo {
  const DueDateInfo({
    required this.isoDate,
    required this.daysRemaining,
    required this.urgency,
    required this.badgeLabel,
  });

  final String isoDate;
  final int daysRemaining;
  final DueUrgency urgency;
  final String badgeLabel;

  Color get badgeColor => switch (urgency) {
        DueUrgency.overdue => const Color(0xFFC62828),
        DueUrgency.today => const Color(0xFFE65100),
        DueUrgency.soon => const Color(0xFFF57C00),
        DueUrgency.upcoming => const Color(0xFF1565C0),
        DueUrgency.none => const Color(0xFF546E7A),
      };

  int get sortPriority => switch (urgency) {
        DueUrgency.overdue => 0,
        DueUrgency.today => 1,
        DueUrgency.soon => 2,
        DueUrgency.upcoming => 3,
        DueUrgency.none => 4,
      };
}

/// Persists Court Pin Map companion metadata inside `SyncMeta` without requiring
/// destructive SQLite schema changes:
/// - `village_overrides` leaders & phone numbers (for 1-tap offline calling)
/// - `photo2` local path & remote `image_url_2` per pin ID
/// - `due_date` (`YYYY-MM-DD`) parsing & urgency badge helpers
class CourtPinMetaStore {
  const CourtPinMetaStore._();

  static const String _metaLeadersKey = 'court_village_leaders_v1';
  static const String _photo2PathPrefix = 'pin_photo2_path_';
  static const String _photo2UrlPrefix = 'pin_photo2_url_';

  static final RegExp _dueDateRe = RegExp(r'(?:นัด/ครบกำหนด:|due_date:)\s*(\d{4}-\d{2}-\d{2})');
  static final RegExp _isoDateRe = RegExp(r'\b(\d{4}-\d{2}-\d{2})\b');
  static final RegExp _cleanAdminRe = RegExp(r'^(?:อำเภอ|อ\.|ตำบล|ต\.|หมู่(?:ที่)?|ม\.)\s*');

  static Map<String, List<VillageLeaderContact>>? _leadersCache;

  static String _normAdmin(String s) => s.trim().replaceAll(_cleanAdminRe, '').trim().toLowerCase();

  static String _leaderKey(String district, String subdistrict, String moo) =>
      '${_normAdmin(district)}|${_normAdmin(subdistrict)}|${_normAdmin(moo)}';

  // ── Photo 2 persistence ────────────────────────────────────────────────────

  static Future<String?> getPhoto2Path(AppDatabase db, String pinId) async {
    final v = (await db.getSyncMeta('$_photo2PathPrefix$pinId'))?.trim();
    return (v != null && v.isNotEmpty) ? v : null;
  }

  static Future<void> setPhoto2Path(AppDatabase db, String pinId, String? path) async {
    await db.setSyncMeta('$_photo2PathPrefix$pinId', (path ?? '').trim());
  }

  static Future<String?> getPhoto2RemoteUrl(AppDatabase db, String pinId) async {
    final v = (await db.getSyncMeta('$_photo2UrlPrefix$pinId'))?.trim();
    return (v != null && v.isNotEmpty && v != 'ไม่มีรูปภาพ') ? v : null;
  }

  static Future<void> setPhoto2RemoteUrl(AppDatabase db, String pinId, String? url) async {
    await db.setSyncMeta('$_photo2UrlPrefix$pinId', (url ?? '').trim());
  }

  // ── Village Leaders persistence & lookup ───────────────────────────────────

  static Future<void> saveVillageLeaders(
    AppDatabase db,
    Map<String, List<VillageLeaderContact>> byKey,
  ) async {
    _leadersCache = byKey;
    final encoded = <String, dynamic>{};
    byKey.forEach((k, list) {
      encoded[k] = list.map((e) => e.toJson()).toList(growable: false);
    });
    await db.setSyncMeta(_metaLeadersKey, jsonEncode(encoded));
  }

  static Future<Map<String, List<VillageLeaderContact>>> loadVillageLeaders(AppDatabase db) async {
    if (_leadersCache != null) return _leadersCache!;
    final raw = await db.getSyncMeta(_metaLeadersKey);
    if (raw == null || raw.trim().isEmpty) {
      _leadersCache = const {};
      return const {};
    }
    try {
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      final map = <String, List<VillageLeaderContact>>{};
      decoded.forEach((k, v) {
        if (v is List) {
          map[k] = v
              .whereType<Map>()
              .map((m) => VillageLeaderContact.fromJson(Map<String, dynamic>.from(m)))
              .where((c) => c.phone.isNotEmpty || c.name.isNotEmpty)
              .toList(growable: false);
        }
      });
      _leadersCache = map;
      return map;
    } catch (_) {
      return const {};
    }
  }

  static String buildLeaderKey({
    required String district,
    required String subdistrict,
    required String moo,
  }) =>
      _leaderKey(district, subdistrict, moo);

  static Future<List<VillageLeaderContact>> findLeadersForAddress(
    AppDatabase db, {
    required String district,
    required String subdistrict,
    String moo = '',
  }) async {
    final map = await loadVillageLeaders(db);
    if (map.isEmpty) return const [];
    final exact = map[_leaderKey(district, subdistrict, moo)];
    if (exact != null && exact.isNotEmpty) return exact;
    if (moo.trim().isNotEmpty) {
      final noDist = map[_leaderKey('', subdistrict, moo)];
      if (noDist != null && noDist.isNotEmpty) return noDist;
    }
    // Fallback: any leader in the same subdistrict if moo wasn't specified
    if (subdistrict.trim().isNotEmpty) {
      final subNorm = _normAdmin(subdistrict);
      final distNorm = _normAdmin(district);
      for (final entry in map.entries) {
        final parts = entry.key.split('|');
        if (parts.length == 3 &&
            parts[1] == subNorm &&
            (distNorm.isEmpty || parts[0] == distNorm) &&
            (moo.trim().isEmpty || parts[2] == _normAdmin(moo))) {
          return entry.value;
        }
      }
    }
    return const [];
  }

  static Future<bool> dialPhone(String rawPhone) async {
    final digits = rawPhone.replaceAll(RegExp(r'[^0-9+]'), '');
    if (digits.isEmpty) return false;
    final uri = Uri.parse('tel:$digits');
    if (await canLaunchUrl(uri)) {
      return launchUrl(uri);
    }
    return false;
  }

  // ── Due-Date Extraction & Urgency Helpers ──────────────────────────────────

  static String? extractDueDate(String? noteOrText) {
    if (noteOrText == null || noteOrText.trim().isEmpty) return null;
    final m = _dueDateRe.firstMatch(noteOrText);
    if (m != null) return m.group(1);
    final raw = noteOrText.trim();
    if (_isoDateRe.hasMatch(raw) && raw.length == 10) return raw;
    return null;
  }

  static DueDateInfo? evaluateDueDate(String? isoDate, {DateTime? nowOverride}) {
    final clean = extractDueDate(isoDate) ?? (isoDate?.trim() ?? '');
    if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(clean)) return null;
    final parsed = DateTime.tryParse(clean);
    if (parsed == null) return null;
    final now = nowOverride ?? DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final target = DateTime(parsed.year, parsed.month, parsed.day);
    final diff = target.difference(today).inDays;

    if (diff < 0) {
      return DueDateInfo(
        isoDate: clean,
        daysRemaining: diff,
        urgency: DueUrgency.overdue,
        badgeLabel: 'เลยกำหนด ${diff.abs()} วัน',
      );
    }
    if (diff == 0) {
      return DueDateInfo(
        isoDate: clean,
        daysRemaining: 0,
        urgency: DueUrgency.today,
        badgeLabel: 'ครบกำหนดวันนี้!',
      );
    }
    if (diff <= 3) {
      return DueDateInfo(
        isoDate: clean,
        daysRemaining: diff,
        urgency: DueUrgency.soon,
        badgeLabel: 'เหลือ $diff วัน',
      );
    }
    return DueDateInfo(
      isoDate: clean,
      daysRemaining: diff,
      urgency: DueUrgency.upcoming,
      badgeLabel: 'ครบกำหนด ${parsed.day}/${parsed.month}/${parsed.year + 543}',
    );
  }
}
