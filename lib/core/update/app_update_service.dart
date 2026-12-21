import 'dart:convert';

import 'package:dio/dio.dart';

class AppUpdateInfo {
  const AppUpdateInfo({
    required this.latestVersion,
    required this.currentVersion,
    required this.hasUpdate,
    required this.releaseUrl,
    this.apkDownloadUrl,
    this.releaseNotes = '',
  });

  final String latestVersion;
  final String currentVersion;
  final bool hasUpdate;
  final String releaseUrl;
  final String? apkDownloadUrl;
  final String releaseNotes;
}

/// Checks GitHub Releases (`bojang404/mymap`) for newer APK versions.
class AppUpdateService {
  AppUpdateService({
    Dio? dio,
    this.currentVersion = defaultCurrentVersion,
    this.repo = defaultRepo,
  }) : _dio = dio ??
            Dio(
              BaseOptions(
                connectTimeout: const Duration(seconds: 6),
                receiveTimeout: const Duration(seconds: 6),
              ),
            );

  static const String defaultCurrentVersion = '1.1.0';
  static const String defaultRepo = 'bojang404/mymap';

  final Dio _dio;
  final String currentVersion;
  final String repo;

  Future<AppUpdateInfo?> checkForUpdate() async {
    try {
      final resp = await _dio.get<dynamic>(
        'https://api.github.com/repos/$repo/releases/latest',
        options: Options(
          responseType: ResponseType.plain,
          headers: const {
            'Accept': 'application/vnd.github+json',
            'User-Agent': 'MyMap-Android/$defaultCurrentVersion',
          },
        ),
      );
      final decoded = resp.data is String
          ? jsonDecode(resp.data as String) as Map<String, dynamic>
          : Map<String, dynamic>.from(resp.data as Map);

      final rawTag = (decoded['tag_name'] ?? '').toString().trim();
      if (rawTag.isEmpty) return null;
      final latest = rawTag.replaceFirst(RegExp(r'^[vV]'), '');
      final htmlUrl = (decoded['html_url'] ?? 'https://github.com/$repo/releases/latest').toString();
      final notes = (decoded['body'] ?? '').toString().trim();

      String? apkUrl;
      final assets = (decoded['assets'] as List?) ?? const [];
      for (final a in assets) {
        if (a is! Map) continue;
        final name = (a['name'] ?? '').toString().toLowerCase();
        final url = (a['browser_download_url'] ?? '').toString();
        if (name.contains('arm64-v8a') && name.endsWith('.apk') && url.isNotEmpty) {
          apkUrl = url;
          break;
        }
        if (apkUrl == null && name.endsWith('.apk') && url.isNotEmpty) {
          apkUrl = url;
        }
      }

      return AppUpdateInfo(
        latestVersion: latest,
        currentVersion: currentVersion,
        hasUpdate: isNewerVersion(latest, currentVersion),
        releaseUrl: htmlUrl,
        apkDownloadUrl: apkUrl,
        releaseNotes: notes,
      );
    } catch (_) {
      return null;
    }
  }

  /// Semantic version comparison: returns true if [remote] > [local].
  static bool isNewerVersion(String remote, String local) {
    List<int> parse(String v) => v
        .replaceFirst(RegExp(r'^[vV]'), '')
        .split('+').first
        .split('.')
        .map((e) => int.tryParse(e.trim()) ?? 0)
        .toList();

    final r = parse(remote);
    final l = parse(local);
    final len = r.length > l.length ? r.length : l.length;
    for (var i = 0; i < len; i++) {
      final rv = i < r.length ? r[i] : 0;
      final lv = i < l.length ? l[i] : 0;
      if (rv > lv) return true;
      if (rv < lv) return false;
    }
    return false;
  }
}
