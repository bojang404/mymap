import 'package:flutter/services.dart';

class VoiceSearchResult {
  const VoiceSearchResult({this.text, this.errorMessage});

  final String? text;
  final String? errorMessage;

  bool get hasText => text != null && text!.trim().isNotEmpty;
}

/// Invokes Android's native `RecognizerIntent.ACTION_RECOGNIZE_SPEECH` via
/// `MainActivity.kt` (`org.phnc.mymap/voice_search`) for lightweight Thai
/// speech-to-text with zero extra runtime permissions or native plugin bloat.
class VoiceSearchService {
  const VoiceSearchService();

  static const MethodChannel channel = MethodChannel('org.phnc.mymap/voice_search');

  Future<VoiceSearchResult> listen({
    String locale = 'th-TH',
    String prompt = 'พูดชื่อสถานที่ หมู่บ้าน หรือบ้านเลขที่...',
  }) async {
    try {
      final raw = await channel.invokeMethod<String>('listen', {
        'locale': locale,
        'prompt': prompt,
      });
      final trimmed = raw?.trim();
      if (trimmed == null || trimmed.isEmpty) {
        return const VoiceSearchResult();
      }
      return VoiceSearchResult(text: trimmed);
    } on PlatformException catch (e) {
      return VoiceSearchResult(
        errorMessage: e.message ?? 'ไม่สามารถเปิดค้นหาด้วยเสียงได้',
      );
    } on MissingPluginException {
      return const VoiceSearchResult(
        errorMessage: 'อุปกรณ์นี้ไม่รองรับการค้นหาด้วยเสียง',
      );
    }
  }
}
