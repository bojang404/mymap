class LowRamConfig {
  const LowRamConfig._();

  static const bool enabled = true;

  /// Runtime toggle for high-spec phones (6-12 GB RAM). Default `false` (2-4 GB safe).
  static bool highRamMode = false;

  // Coords-and-notes-first MVP; photos opt-in only.
  static const bool enablePhotoCaptureByDefault = false;
  static const bool enablePhotoSyncByDefault = false;
  static const int maxPhotosPerPin = 1;

  // Static compile-time defaults: allow native roof-level satellite zoom (z19)
  // without increasing tile count or pin budgets on low-RAM devices.
  static const double maxMapZoom = 19.0;
  static const int maxViewportPins = enabled ? 400 : 1500;
  static const Duration cameraDebounce = Duration(milliseconds: enabled ? 250 : 180);

  // Runtime effective budgets (automatically scale up when High-RAM Mode is ON)
  static double get effectiveMaxMapZoom => highRamMode ? 19.0 : maxMapZoom;
  static int get effectiveMaxViewportPins => highRamMode ? 1500 : maxViewportPins;
  static int get effectiveSearchLimit => highRamMode ? 40 : searchLimit;
  static int get effectiveSyncBatchSize => highRamMode ? 50 : syncBatchSize;

  // Search & list budgets
  static const Duration searchDebounce = Duration(milliseconds: enabled ? 300 : 200);
  static const int searchLimit = enabled ? 20 : 40;
  static const int listThumbCacheWidth = enabled ? 200 : 320;

  // Optional photo compression budgets
  static const int maxPhotoDimension = enabled ? 1024 : 1280;
  static const int jpegQuality = enabled ? 72 : 82;
  static const int photoUploadConcurrency = 1;

  // Sync & SQLite budgets
  static const int syncBatchSize = enabled ? 20 : 50;
  static const int sqliteCacheSizeKb = enabled ? -2048 : -8192;
  static const int sqliteMmapSize = enabled ? 0 : 16 * 1024 * 1024;
}
