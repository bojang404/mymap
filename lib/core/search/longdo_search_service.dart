import 'dart:convert';

import 'package:dio/dio.dart';

/// Build-time Longdo Map API key via `--dart-define=LONGDO_API_KEY=...`.
/// Never hardcode keys in committed source files.
const String kLongdoApiKey = String.fromEnvironment('LONGDO_API_KEY', defaultValue: '');

class LongdoSearchPlace {
  const LongdoSearchPlace({
    required this.id,
    required this.name,
    required this.lat,
    required this.lng,
    this.address = '',
    this.tel = '',
    this.type = '',
  });

  final String id;
  final String name;
  final double lat;
  final double lng;
  final String address;
  final String tel;
  final String type;
}

/// On-demand online Thai address/POI search backed by Longdo Map Search API.
/// Complements offline search when the device has internet connectivity.
class LongdoSearchService {
  LongdoSearchService({
    Dio? dio,
    String? apiKey,
  })  : _dio = dio ??
            Dio(
              BaseOptions(
                connectTimeout: const Duration(seconds: 6),
                receiveTimeout: const Duration(seconds: 8),
              ),
            ),
        _apiKey = (apiKey ?? kLongdoApiKey).trim();

  static const String endpoint = 'https://search.longdo.com/mapsearch/json/search';

  final Dio _dio;
  final String _apiKey;

  bool get isConfigured => _apiKey.isNotEmpty;

  Future<List<LongdoSearchPlace>> search(
    String keyword, {
    double? nearLat,
    double? nearLng,
    int limit = 10,
  }) async {
    final q = keyword.trim();
    if (q.isEmpty || !isConfigured) return const [];

    final params = <String, dynamic>{
      'keyword': q,
      'limit': limit,
      'locale': 'th',
      'key': _apiKey,
    };
    if (nearLat != null && nearLng != null) {
      params['lat'] = nearLat;
      params['lon'] = nearLng;
    }

    final resp = await _dio.get<dynamic>(
      endpoint,
      queryParameters: params,
      options: Options(responseType: ResponseType.plain),
    );
    final decoded = resp.data is String
        ? jsonDecode(resp.data as String) as Map<String, dynamic>
        : Map<String, dynamic>.from(resp.data as Map);

    final rawList = (decoded['data'] as List?) ?? const [];
    final results = <LongdoSearchPlace>[];
    final seen = <String>{};

    for (final item in rawList) {
      if (item is! Map) continue;
      final name = (item['name'] ?? '').toString().trim();
      final lat = (item['lat'] as num?)?.toDouble();
      final lon = (item['lon'] as num?)?.toDouble();
      if (name.isEmpty || lat == null || lon == null) continue;

      // Deduplicate identical names within ~50m
      final dedupKey = '${name.toLowerCase()}_${(lat * 2000).round()}_${(lon * 2000).round()}';
      if (!seen.add(dedupKey)) continue;

      results.add(
        LongdoSearchPlace(
          id: (item['id'] ?? dedupKey).toString(),
          name: name,
          lat: lat,
          lng: lon,
          address: (item['address'] ?? '').toString().trim(),
          tel: (item['tel'] ?? '').toString().trim(),
          type: (item['type'] ?? '').toString().trim(),
        ),
      );
    }
    return results;
  }
}
