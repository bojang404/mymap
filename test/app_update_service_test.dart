import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:osm_pinmap_offline/core/update/app_update_service.dart';

class _FakeGitHubAdapter implements HttpClientAdapter {
  _FakeGitHubAdapter(this.payload);
  final Map<String, dynamic> payload;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    return ResponseBody.fromString(
      jsonEncode(payload),
      200,
      headers: {
        Headers.contentTypeHeader: ['application/json; charset=utf-8'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  test('isNewerVersion compares semantic versions accurately', () {
    expect(AppUpdateService.isNewerVersion('v1.0.3', '1.0.2'), isTrue);
    expect(AppUpdateService.isNewerVersion('1.1.0', '1.0.9'), isTrue);
    expect(AppUpdateService.isNewerVersion('v2.0.0', '1.9.9'), isTrue);
    expect(AppUpdateService.isNewerVersion('v1.0.2', '1.0.2'), isFalse);
    expect(AppUpdateService.isNewerVersion('1.0.1', '1.0.2'), isFalse);
  });

  test('checkForUpdate parses GitHub latest release and selects arm64 APK', () async {
    final dio = Dio()
      ..httpClientAdapter = _FakeGitHubAdapter({
        'tag_name': 'v1.0.3',
        'html_url': 'https://github.com/bojang404/mymap/releases/tag/v1.0.3',
        'body': 'อัปเดตใหม่',
        'assets': [
          {
            'name': 'MyMap-v1.0.3-armeabi-v7a.apk',
            'browser_download_url': 'https://example.com/v7a.apk',
          },
          {
            'name': 'MyMap-v1.0.3-arm64-v8a.apk',
            'browser_download_url': 'https://example.com/arm64.apk',
          },
        ],
      });

    final service = AppUpdateService(dio: dio, currentVersion: '1.0.2');
    final info = await service.checkForUpdate();
    expect(info, isNotNull);
    expect(info!.hasUpdate, isTrue);
    expect(info.latestVersion, '1.0.3');
    expect(info.apkDownloadUrl, 'https://example.com/arm64.apk');
  });
}
