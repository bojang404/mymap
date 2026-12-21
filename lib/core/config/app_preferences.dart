import '../db/app_database.dart';

/// Lightweight runtime user preferences persisted inside SQLite `SyncMeta`.
class AppPreferences {
  AppPreferences._();

  static const String metaProximityMeters = 'pref_proximity_meters';
  static const String metaTtsSpeechRate = 'pref_tts_speech_rate';

  /// Proximity radar radius in meters (`0` disables the radar alert).
  static double proximityAlertMeters = 300.0;

  /// Thai TTS speech rate (`0.42` = slow, `0.52` = normal, `0.62` = fast).
  static double ttsSpeechRate = 0.52;

  static Future<void> load(AppDatabase db) async {
    final prox = await db.getSyncMeta(metaProximityMeters);
    if (prox != null) {
      final parsed = double.tryParse(prox);
      if (parsed != null && parsed >= 0 && parsed <= 2000) {
        proximityAlertMeters = parsed;
      }
    }
    final rate = await db.getSyncMeta(metaTtsSpeechRate);
    if (rate != null) {
      final parsed = double.tryParse(rate);
      if (parsed != null && parsed >= 0.3 && parsed <= 0.8) {
        ttsSpeechRate = parsed;
      }
    }
  }

  static Future<void> setProximityAlertMeters(AppDatabase db, double meters) async {
    proximityAlertMeters = meters;
    await db.setSyncMeta(metaProximityMeters, meters.toStringAsFixed(0));
  }

  static Future<void> setTtsSpeechRate(AppDatabase db, double rate) async {
    ttsSpeechRate = rate;
    await db.setSyncMeta(metaTtsSpeechRate, rate.toStringAsFixed(2));
  }
}
