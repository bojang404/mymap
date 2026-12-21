import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:osm_pinmap_offline/core/search/voice_search_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const service = VoiceSearchService();

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(VoiceSearchService.channel, null);
  });

  test('returns trimmed Thai speech text from native channel', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(VoiceSearchService.channel, (call) async {
      expect(call.method, 'listen');
      final args = Map<String, dynamic>.from(call.arguments as Map);
      expect(args['locale'], 'th-TH');
      return '  ศาลจังหวัดพล  ';
    });

    final res = await service.listen();
    expect(res.hasText, isTrue);
    expect(res.text, 'ศาลจังหวัดพล');
    expect(res.errorMessage, isNull);
  });

  test('handles cancellation (null) and unavailable recognizer gracefully', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(VoiceSearchService.channel, (_) async => null);

    final cancelled = await service.listen();
    expect(cancelled.hasText, isFalse);
    expect(cancelled.errorMessage, isNull);

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(VoiceSearchService.channel, (_) async {
      throw PlatformException(
        code: 'UNAVAILABLE',
        message: 'ไม่พบบริการรับรู้เสียงพูดบนเครื่องนี้',
      );
    });

    final unavailable = await service.listen();
    expect(unavailable.hasText, isFalse);
    expect(unavailable.errorMessage, contains('ไม่พบบริการ'));
  });
}
