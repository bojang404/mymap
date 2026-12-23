import 'dart:math' as math;

import '../db/app_database.dart';

/// Layer 2 runtime spatial deduplicator for [PlaceLandmark] lists shown on the
/// map viewport or in search results.
///
/// Prevents overlapping Thai + English-only points (e.g. `ปตท.` next to
/// `PTT Station`) and overlapping Core + Add-on pack points from cluttering
/// the map while strictly preserving distinct official Moo villages (`ม.1` vs `ม.2`).
class LandmarkDeduplicator {
  const LandmarkDeduplicator._();

  static final RegExp _thaiRe = RegExp(r'[\u0E00-\u0E7F]');
  static final RegExp _latinRe = RegExp(r'[A-Za-z]');
  static final RegExp _mooRe = RegExp(r'(?:ม\.|หมู่(?:ที่)?\s*)(\d+)');
  static final RegExp _adminSplitRe = RegExp(r'\s+(?:ม\.|หมู่|ต\.|อ\.|จ\.|แขวง|เขต)');
  static final RegExp _punctRe = RegExp(r'[\s\-\.\(\)]+');

  static const Set<String> _villageTypes = {
    'moo_village',
    'village',
    'hamlet',
    'town',
    'city',
    'suburb',
    'neighbourhood',
    'quarter',
    'community',
  };

  static const List<String> _thaiPrefixes = [
    'บ้าน',
    'ชุมชน',
    'วัด',
    'โรงเรียน',
    'รร.',
    'ปั๊มน้ำมัน',
    'สถานีบริการน้ำมัน',
  ];

  static bool hasThai(String text) => _thaiRe.hasMatch(text);

  static bool isEnglishOnly(String text) => !hasThai(text) && _latinRe.hasMatch(text);

  static String categoryBucket(String placeType) {
    final pt = placeType.trim().toLowerCase();
    return _villageTypes.contains(pt) ? 'village' : pt;
  }

  static String? extractMoo(String name) => _mooRe.firstMatch(name)?.group(1);

  static String normalizeBaseThai(String name) {
    var s = name.trim().toLowerCase();
    s = s.split(_adminSplitRe).first;
    for (final pfx in _thaiPrefixes) {
      if (s.startsWith(pfx) && s.length > pfx.length + 1) {
        s = s.substring(pfx.length).trim();
        break;
      }
    }
    return s.replaceAll(_punctRe, '');
  }

  static int _sourceRank(PlaceLandmark lm) {
    if (lm.id.startsWith('kk8_moo_') || lm.placeType == 'moo_village') return 5;
    if (lm.id.startsWith('kk_') || lm.id.startsWith('longdo_')) return 4;
    if (lm.id.startsWith('thv_')) return 3;
    if (lm.id.startsWith('hdx_') || lm.id.startsWith('pl_')) return 2;
    return 1;
  }

  static int _comparePriority(PlaceLandmark a, PlaceLandmark b) {
    final thaiA = hasThai(a.name) ? 1 : 0;
    final thaiB = hasThai(b.name) ? 1 : 0;
    if (thaiA != thaiB) return thaiB.compareTo(thaiA);
    final srcA = _sourceRank(a);
    final srcB = _sourceRank(b);
    if (srcA != srcB) return srcB.compareTo(srcA);
    return b.name.length.compareTo(a.name.length);
  }

  static double _approxDistM(double lat1, double lng1, double lat2, double lng2) {
    // Fast equirectangular distance accurate within <0.2% at Thailand latitudes (~15°N)
    const mPerDegLat = 111320.0;
    const mPerDegLng = 107500.0;
    final dy = (lat2 - lat1) * mPerDegLat;
    final dx = (lng2 - lng1) * mPerDegLng;
    return math.sqrt(dx * dx + dy * dy);
  }

  /// Deduplicates [items] spatially by category bucket.
  ///
  /// When [preserveInputOrder] is true (e.g. for search results), kept items
  /// retain their original relevance order while still letting higher-priority
  /// Thai/Core records win over nearby English-only or lower-priority duplicates.
  static List<PlaceLandmark> deduplicate(
    List<PlaceLandmark> items, {
    int? limit,
    bool preserveInputOrder = false,
  }) {
    if (items.length <= 1) {
      return (limit != null && items.length > limit) ? items.sublist(0, limit) : items;
    }

    final indexed = <(int origIdx, PlaceLandmark lm)>[
      for (var i = 0; i < items.length; i++) (i, items[i]),
    ];
    indexed.sort((a, b) => _comparePriority(a.$2, b.$2));

    final kept = <(int origIdx, PlaceLandmark lm, String bucket, String? moo, String base)>[];

    for (final entry in indexed) {
      final lm = entry.$2;
      final bucket = categoryBucket(lm.placeType);
      final enOnly = isEnglishOnly(lm.name);
      final moo = extractMoo(lm.name);
      final base = enOnly ? '' : normalizeBaseThai(lm.name);
      final maxEnDist = bucket == 'village' ? 300.0 : 120.0;
      final maxThDist = bucket == 'village' ? 250.0 : 80.0;

      var suppressed = false;
      for (final cand in kept) {
        if (cand.$3 != bucket) continue;
        // Never suppress an official DOPA kk8_moo_ village against another kk8_moo_
        if (lm.id.startsWith('kk8_moo_') && cand.$2.id.startsWith('kk8_moo_')) continue;
        // Never suppress distinct Moo numbers (e.g. ม.1 vs ม.2)
        if (moo != null && cand.$4 != null && moo != cand.$4) continue;

        final dist = _approxDistM(lm.lat, lm.lng, cand.$2.lat, cand.$2.lng);
        if (enOnly) {
          if (dist <= maxEnDist && hasThai(cand.$2.name)) {
            suppressed = true;
            break;
          }
        } else if (dist <= maxThDist) {
          final candBase = cand.$5;
          if (base.isNotEmpty &&
              candBase.isNotEmpty &&
              (base == candBase ||
                  (base.length >= 3 &&
                      candBase.length >= 3 &&
                      (base.contains(candBase) || candBase.contains(base))))) {
            suppressed = true;
            break;
          }
        }
      }

      if (!suppressed) {
        kept.add((entry.$1, lm, bucket, moo, base));
      }
    }

    if (preserveInputOrder) {
      kept.sort((a, b) => a.$1.compareTo(b.$1));
    }

    final result = kept.map((e) => e.$2).toList(growable: false);
    if (limit != null && result.length > limit) {
      return result.sublist(0, limit);
    }
    return result;
  }
}
