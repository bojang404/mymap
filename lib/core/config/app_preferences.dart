import 'package:flutter/material.dart';

import '../db/app_database.dart';

/// Lightweight runtime user preferences persisted inside SQLite `SyncMeta`.
class AppPreferences {
  AppPreferences._();

  static const String metaProximityMeters = 'pref_proximity_meters';
  static const String metaTtsSpeechRate = 'pref_tts_speech_rate';
  static const String metaDefaultAssignee = 'pref_default_assignee';
  static const String metaPhotoWatermark = 'pref_photo_watermark';
  static const String metaPoiCategories = 'pref_poi_categories_v1';
  static const String metaThemeMode = 'pref_theme_mode';
  static const String metaTextScale = 'pref_text_scale';
  static const String metaHomeBaseName = 'pref_home_base_name';
  static const String metaHomeBaseLat = 'pref_home_base_lat';
  static const String metaHomeBaseLng = 'pref_home_base_lng';
  static const String metaLastCamera = 'pref_last_camera_v1';

  /// Last saved map camera position (restored on next app launch).
  static double? lastCameraLat;
  static double? lastCameraLng;
  static double? lastCameraZoom;

  /// Default Home Base (Phol Provincial Court — user customizable in Settings).
  static String homeBaseName = 'ศาลจังหวัดพล';
  static double homeBaseLat = 15.81650;
  static double homeBaseLng = 102.59880;

  /// Reactive app theme mode (`system`, `light`, or `dark`).
  static final ValueNotifier<ThemeMode> themeModeNotifier = ValueNotifier(ThemeMode.system);

  /// Reactive in-app text scale (`1.0` = normal, `1.15` = large, `1.30` = extra large).
  static final ValueNotifier<double> textScaleNotifier = ValueNotifier(1.0);

  static const Set<String> defaultPoiCategories = {
    'government',
    'school',
    'fuel',
    'market',
    'restaurant',
    'justice',
    'hospital',
    'temple',
    'cafe',
    'lodging',
    'auto',
    'tourism',
  };

  /// Selected POI & village categories to show on the map.
  static Set<String> enabledPoiCategories = Set<String>.from(defaultPoiCategories);

  /// Proximity radar radius in meters (`0` disables the radar alert).
  static double proximityAlertMeters = 300.0;

  /// Thai TTS speech rate (`0.42` = slow, `0.52` = normal, `0.62` = fast).
  static double ttsSpeechRate = 0.52;

  /// Default team/officer name prefilled for new pins, visit logs, and trip logs.
  static String defaultAssignee = '';

  /// Whether newly captured photos get stamped with Date + GPS + HouseNo watermark (no time).
  static bool photoWatermarkEnabled = true;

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
    defaultAssignee = (await db.getSyncMeta(metaDefaultAssignee))?.trim() ?? '';
    final wm = await db.getSyncMeta(metaPhotoWatermark);
    if (wm != null) {
      photoWatermarkEnabled = wm != 'false';
    }
    final cats = await db.getSyncMeta(metaPoiCategories);
    if (cats != null) {
      enabledPoiCategories = cats.trim().isEmpty
          ? <String>{}
          : cats.split(',').map((e) => e.trim()).where((e) => e.isNotEmpty).toSet();
    }
    final tm = (await db.getSyncMeta(metaThemeMode))?.trim();
    themeModeNotifier.value = switch (tm) {
      'light' => ThemeMode.light,
      'dark' => ThemeMode.dark,
      _ => ThemeMode.system,
    };
    final ts = double.tryParse((await db.getSyncMeta(metaTextScale)) ?? '');
    if (ts != null && ts >= 0.85 && ts <= 1.5) {
      textScaleNotifier.value = ts;
    }
    final hbName = (await db.getSyncMeta(metaHomeBaseName))?.trim();
    if (hbName != null && hbName.isNotEmpty) homeBaseName = hbName;
    final hbLat = double.tryParse((await db.getSyncMeta(metaHomeBaseLat)) ?? '');
    final hbLng = double.tryParse((await db.getSyncMeta(metaHomeBaseLng)) ?? '');
    if (hbLat != null && hbLng != null && hbLat.abs() <= 90 && hbLng.abs() <= 180) {
      homeBaseLat = hbLat;
      homeBaseLng = hbLng;
    }
    final camRaw = (await db.getSyncMeta(metaLastCamera))?.trim();
    if (camRaw != null && camRaw.isNotEmpty) {
      final parts = camRaw.split(',');
      if (parts.length == 3) {
        final clat = double.tryParse(parts[0]);
        final clng = double.tryParse(parts[1]);
        final czoom = double.tryParse(parts[2]);
        if (clat != null &&
            clng != null &&
            czoom != null &&
            clat.abs() <= 90 &&
            clng.abs() <= 180 &&
            czoom >= 5.0 &&
            czoom <= 20.0) {
          lastCameraLat = clat;
          lastCameraLng = clng;
          lastCameraZoom = czoom;
        }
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

  static Future<void> setDefaultAssignee(AppDatabase db, String name) async {
    defaultAssignee = name.trim();
    await db.setSyncMeta(metaDefaultAssignee, defaultAssignee);
  }

  static Future<void> setPhotoWatermarkEnabled(AppDatabase db, bool enabled) async {
    photoWatermarkEnabled = enabled;
    await db.setSyncMeta(metaPhotoWatermark, enabled ? 'true' : 'false');
  }

  static Future<void> setEnabledPoiCategories(AppDatabase db, Set<String> categories) async {
    enabledPoiCategories = Set<String>.from(categories);
    await db.setSyncMeta(metaPoiCategories, enabledPoiCategories.join(','));
  }

  static Future<void> setThemeMode(AppDatabase db, ThemeMode mode) async {
    themeModeNotifier.value = mode;
    final raw = switch (mode) {
      ThemeMode.light => 'light',
      ThemeMode.dark => 'dark',
      ThemeMode.system => 'system',
    };
    await db.setSyncMeta(metaThemeMode, raw);
  }

  static Future<void> setTextScale(AppDatabase db, double scale) async {
    final clamped = scale.clamp(0.85, 1.5);
    textScaleNotifier.value = clamped;
    await db.setSyncMeta(metaTextScale, clamped.toStringAsFixed(2));
  }

  static Future<void> setHomeBase(
    AppDatabase db, {
    required String name,
    required double lat,
    required double lng,
  }) async {
    homeBaseName = name.trim().isEmpty ? 'สำนักงาน' : name.trim();
    homeBaseLat = lat;
    homeBaseLng = lng;
    await db.setSyncMeta(metaHomeBaseName, homeBaseName);
    await db.setSyncMeta(metaHomeBaseLat, lat.toStringAsFixed(6));
    await db.setSyncMeta(metaHomeBaseLng, lng.toStringAsFixed(6));
  }

  static Future<void> setLastCamera(
    AppDatabase db,
    double lat,
    double lng,
    double zoom,
  ) async {
    lastCameraLat = lat;
    lastCameraLng = lng;
    lastCameraZoom = zoom;
    await db.setSyncMeta(
      metaLastCamera,
      '${lat.toStringAsFixed(5)},${lng.toStringAsFixed(5)},${zoom.toStringAsFixed(2)}',
    );
  }
}
