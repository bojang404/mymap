# Handoff Spec: Offline House Pin & Navigation App (Flutter + OSM)

## 1. Goal, Coverage & Team Scale
- **Platform:** Flutter (Android primary, `.apk` via `--split-per-abi`, tuned for low-RAM **2–4 GB** field devices)
- **MVP Mode:** Coordinates + address + notes first (`enablePhotoCaptureByDefault = false`, `enablePhotoSyncByDefault = false`), keeping nullable photo columns for opt-in future use
- **Coverage:** OpenStreetMap (`thailand-latest.osm.pbf` sliced to 8 districts in Khon Kaen — พล, บ้านไผ่, แวงน้อย, แวงใหญ่, ชนบท, หนองสองห้อง, เปือยน้อย, โนนศิลา; zones `Z01–Z23`)
- **Backend / Sync:** Serverless Sync (no VPS required) — Flutter ↔ Google Apps Script Web App ↔ Google Sheets (`house_pins`, `idempotency_log`) + Google Drive (opt-in photos); suitable for **≤ 30 field users** with batching and queue separation

## 2. Low-RAM Budgets (`lib/core/config/low_ram_config.dart`)
- `maxMapZoom`: `17.5` | `maxViewportPins`: `400` | `cameraDebounce`: `250 ms`
- `searchDebounce`: `300 ms` | `searchLimit`: `20` | `listThumbCacheWidth`: `200 px`
- `syncBatchSize`: `20` | `photoUploadConcurrency`: `1` (opt-in)
- SQLite PRAGMAs: `WAL`, `NORMAL`, `MEMORY`, `cache_size = -2048`, `mmap_size = 0`

## 3. Data Sources & Pre-Import Geocoding
- **Free:** Geofabrik OSM Thailand (`.osm.pbf` / `.mbtiles`), HDX Populated Places, HDX Buildings, Google Open Buildings (v3)
- **Paid / API:** NOSTRA Map / GeoData, Pinpoint (`pin-point.co`), Longdo Map
- **Pre-import script:** `tools/geocode_to_drift_csv.py` (SQLite cache, Nominatim 1.1s rate limit or Longdo, skips blank `lat`/`lng` guard in Drift import)

## 4. Pending Implementation Tasks for Antigravity
- [ ] Run `dart run build_runner build --delete-conflicting-outputs` to generate `app_database.g.dart`
- [ ] Implement `ViewportPinLoader` using MapLibre GeoJSON source clustering + debounced camera moves
- [ ] Implement `Code.gs` (`sync_batch`, `pull_delta`, opt-in `upload_photo` with `LockService`, `CacheService`, and optimistic `version` `CONFLICT` checks)
- [ ] Implement Flutter `SyncService` + Android Share Sheet intent filters + KMZ/CSV/KML import with deduplication modal
