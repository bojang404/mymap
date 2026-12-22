const SHEET_PINS = 'house_pins';
const SHEET_IDEMP = 'idempotency_log';
const DEFAULT_PHOTO_FOLDER_NAME = 'OSM_PinMap_Photos';
const MAX_PHOTO_BYTES = 2 * 1024 * 1024; // 2 MB cap for low-RAM field devices
const IDEMP_CACHE_TTL_SECONDS = 21600; // 6 hours (Apps Script max)
const LOCK_TIMEOUT_MS = 30000;

const HEADERS = [
  'id', 'version', 'house_no', 'moo', 'soi', 'road', 'subdistrict', 'district',
  'province', 'zone_code', 'ref_code', 'lat', 'lng', 'gps_accuracy',
  'visit_status', 'recipient_name', 'recipient_role', 'assignee', 'note',
  'photo_drive_id', 'deleted_at', 'updated_at', 'updated_by_device', 'last_idempotency_key'
];
const PHOTO_DRIVE_ID_COL = HEADERS.indexOf('photo_drive_id');

const IDEMP_HEADERS = ['idempotency_key', 'payload_hash', 'result_json', 'created_at'];

function doGet() {
  return jsonOut({
    ok: true,
    service: 'osm-pinmap-sync',
    photo_sync_enabled: isPhotoSyncEnabled(),
    server_time: new Date().toISOString()
  });
}

function doPost(e) {
  try {
    const raw = (e && e.postData && e.postData.contents) ? e.postData.contents : '{}';
    const body = JSON.parse(raw);

    if (!isAuthorized(body)) {
      return jsonOut({ ok: false, error: 'UNAUTHORIZED' });
    }

    const action = String(body.action || 'sync_batch');

    // Read-only pull_delta runs without holding the script write lock.
    if (action === 'pull_delta') {
      return jsonOut(handlePullDelta(body));
    }

    const lock = LockService.getScriptLock();
    lock.waitLock(LOCK_TIMEOUT_MS);
    try {
      if (action === 'sync_batch') {
        return jsonOut(handleSyncBatch(body));
      }
      if (action === 'upload_photo') {
        return jsonOut(handleUploadPhoto(body));
      }
      return jsonOut({ ok: false, error: 'UNKNOWN_ACTION', action: action });
    } finally {
      lock.releaseLock();
    }
  } catch (err) {
    return jsonOut({
      ok: false,
      error: 'INTERNAL_ERROR',
      message: String(err && err.message ? err.message : err)
    });
  }
}

function handleSyncBatch(body) {
  const ss = SpreadsheetApp.getActive();
  const sheet = ensureSheet(ss, SHEET_PINS, HEADERS);
  const idempSheet = ensureSheet(ss, SHEET_IDEMP, IDEMP_HEADERS);
  const cache = CacheService.getScriptCache();

  const data = sheet.getDataRange().getValues();
  const rowById = new Map();
  const rowValuesById = new Map();
  for (let r = 1; r < data.length; r++) {
    const id = String(data[r][0] || '').trim();
    if (id) {
      rowById.set(id, r + 1);
      rowValuesById.set(id, data[r]);
    }
  }

  let idempSheetMap = null;
  const deviceId = String(body.device_id || '');
  const items = Array.isArray(body.items) ? body.items : [];
  const results = [];

  for (let i = 0; i < items.length; i++) {
    const item = items[i] || {};
    const key = String(item.idempotency_key || '').trim();
    const rec = item.record || {};
    const pinId = String(rec.id || '').trim();

    if (!pinId) {
      results.push({ id: '', idempotency_key: key, status: 'ERROR', reason: 'MISSING_ID' });
      continue;
    }

    const lat = Number(rec.lat);
    const lng = Number(rec.lng);
    if (!isFinite(lat) || !isFinite(lng)) {
      results.push({ id: pinId, idempotency_key: key, status: 'ERROR', reason: 'INVALID_COORDS' });
      continue;
    }

    const hash = hashPayload(rec);
    const cached = lookupIdempotency(cache, idempSheet, key, function () {
      if (!idempSheetMap) {
        idempSheetMap = loadIdempotencyMap(idempSheet);
      }
      return idempSheetMap;
    });

    if (cached) {
      if (cached.hash === hash) {
        results.push(cached.result);
      } else {
        results.push({
          id: pinId,
          idempotency_key: key,
          status: 'ERROR',
          reason: 'IDEMPOTENCY_CONFLICT'
        });
      }
      continue;
    }

    const existingRow = rowById.get(pinId);
    const baseVersion = Number(item.base_version || 0);
    const forceOverwrite = Boolean(item.force_overwrite);
    const nowIso = new Date().toISOString();

    if (!existingRow) {
      const nextVersion = 1;
      const rowValues = toRow(rec, nextVersion, nowIso, deviceId, key);
      sheet.appendRow(rowValues);
      const newRowNum = sheet.getLastRow();
      rowById.set(pinId, newRowNum);
      rowValuesById.set(pinId, rowValues);

      const res = {
        id: pinId,
        idempotency_key: key,
        status: 'APPLIED',
        server_version: nextVersion,
        updated_at: nowIso
      };
      saveIdempotency(cache, idempSheet, idempSheetMap, key, hash, res);
      results.push(res);
      continue;
    }

    const currentVals = rowValuesById.get(pinId) || sheet.getRange(existingRow, 1, 1, HEADERS.length).getValues()[0];
    const currentVersion = Number(currentVals[1] || 1);

    if (!forceOverwrite && baseVersion !== currentVersion) {
      results.push({
        id: pinId,
        idempotency_key: key,
        status: 'CONFLICT',
        reason: 'VERSION_MISMATCH',
        server_version: currentVersion,
        server_record: fromRow(currentVals),
        client_record: rec
      });
      continue;
    }

    const nextVersion = currentVersion + 1;
    // Preserve existing photo_drive_id when metadata sync doesn't send one.
    const mergedRec = Object.assign({}, rec, {
      photo_drive_id: rec.photo_drive_id || currentVals[PHOTO_DRIVE_ID_COL] || ''
    });
    const updatedRow = toRow(mergedRec, nextVersion, nowIso, deviceId, key);
    sheet.getRange(existingRow, 1, 1, HEADERS.length).setValues([updatedRow]);
    rowValuesById.set(pinId, updatedRow);

    const res = {
      id: pinId,
      idempotency_key: key,
      status: 'APPLIED',
      server_version: nextVersion,
      updated_at: nowIso
    };
    saveIdempotency(cache, idempSheet, idempSheetMap, key, hash, res);
    results.push(res);
  }

  return {
    ok: true,
    batch_id: String(body.batch_id || ''),
    server_time: new Date().toISOString(),
    results: results
  };
}

function handlePullDelta(body) {
  const ss = SpreadsheetApp.getActive();
  const sheet = ensureSheet(ss, SHEET_PINS, HEADERS);
  const since = String(body.since || '').trim();
  const zoneCode = String(body.zone_code || '').trim();
  const rawLimit = Number(body.limit || 200);
  const limit = Math.max(1, Math.min(isFinite(rawLimit) ? rawLimit : 200, 500));

  const values = sheet.getDataRange().getValues();
  const matched = [];
  for (let r = 1; r < values.length; r++) {
    const obj = fromRow(values[r]);
    if (!obj.id) continue;
    if (zoneCode && String(obj.zone_code || '') !== zoneCode) continue;
    if (!since || String(obj.updated_at || '') > since) {
      matched.push(obj);
    }
  }

  matched.sort(function (a, b) {
    return String(a.updated_at || '').localeCompare(String(b.updated_at || ''));
  });

  const hasMore = matched.length > limit;
  const page = hasMore ? matched.slice(0, limit) : matched;
  const nextCursor = page.length > 0 ? String(page[page.length - 1].updated_at || since) : since;

  return {
    ok: true,
    server_time: new Date().toISOString(),
    records: page,
    has_more: hasMore,
    next_cursor: nextCursor
  };
}

/**
 * Opt-in photo upload endpoint (disabled by default for MVP).
 * Set Script Property `ENABLE_PHOTO_SYNC=true` and optionally `PHOTO_DRIVE_FOLDER_ID`
 * to activate.
 */
function handleUploadPhoto(body) {
  if (!isPhotoSyncEnabled()) {
    return { ok: false, status: 'ERROR', reason: 'PHOTO_SYNC_DISABLED' };
  }

  const pinId = String(body.pin_id || '').trim();
  const key = String(body.idempotency_key || '').trim();
  const deviceId = String(body.device_id || '');
  const baseVersion = Number(body.base_version || 0);
  const base64Data = String(body.base64_data || '');
  const mimeType = String(body.mime_type || 'image/jpeg');
  const fileName = String(body.file_name || (pinId + '.jpg'));

  if (!pinId || !base64Data) {
    return { ok: false, status: 'ERROR', reason: 'MISSING_PIN_OR_DATA' };
  }

  const ss = SpreadsheetApp.getActive();
  const sheet = ensureSheet(ss, SHEET_PINS, HEADERS);
  const idempSheet = ensureSheet(ss, SHEET_IDEMP, IDEMP_HEADERS);
  const cache = CacheService.getScriptCache();

  const payloadHash = hashPayload({ pin_id: pinId, file_name: fileName, len: base64Data.length, head: base64Data.slice(0, 64) });
  let idempSheetMap = null;
  const cached = lookupIdempotency(cache, idempSheet, key, function () {
    if (!idempSheetMap) idempSheetMap = loadIdempotencyMap(idempSheet);
    return idempSheetMap;
  });
  if (cached) {
    if (cached.hash === payloadHash) {
      return Object.assign({ ok: true }, cached.result);
    }
    return { ok: false, id: pinId, idempotency_key: key, status: 'ERROR', reason: 'IDEMPOTENCY_CONFLICT' };
  }

  const bytes = Utilities.base64Decode(base64Data);
  if (bytes.length > MAX_PHOTO_BYTES) {
    return { ok: false, id: pinId, status: 'ERROR', reason: 'PHOTO_TOO_LARGE' };
  }

  const data = sheet.getDataRange().getValues();
  let existingRow = -1;
  let currentVals = null;
  for (let r = 1; r < data.length; r++) {
    if (String(data[r][0] || '').trim() === pinId) {
      existingRow = r + 1;
      currentVals = data[r];
      break;
    }
  }

  if (existingRow === -1) {
    return { ok: false, id: pinId, status: 'ERROR', reason: 'PIN_NOT_FOUND' };
  }

  const currentVersion = Number(currentVals[1] || 1);
  if (baseVersion > 0 && baseVersion !== currentVersion) {
    return {
      ok: true,
      id: pinId,
      idempotency_key: key,
      status: 'CONFLICT',
      reason: 'VERSION_MISMATCH',
      server_version: currentVersion,
      server_record: fromRow(currentVals)
    };
  }

  const folder = getOrCreatePhotoFolder();
  const blob = Utilities.newBlob(bytes, mimeType, fileName);
  const file = folder.createFile(blob);
  const driveId = file.getId();

  const nextVersion = currentVersion + 1;
  const nowIso = new Date().toISOString();
  const rec = fromRow(currentVals);
  rec.photo_drive_id = driveId;

  const updatedRow = toRow(rec, nextVersion, nowIso, deviceId, key);
  sheet.getRange(existingRow, 1, 1, HEADERS.length).setValues([updatedRow]);

  const res = {
    id: pinId,
    idempotency_key: key,
    status: 'APPLIED',
    photo_drive_id: driveId,
    server_version: nextVersion,
    updated_at: nowIso
  };
  saveIdempotency(cache, idempSheet, idempSheetMap, key, payloadHash, res);
  return Object.assign({ ok: true }, res);
}

function isAuthorized(body) {
  const expected = PropertiesService.getScriptProperties().getProperty('SYNC_API_KEY');
  if (!expected) return true;
  return String(body.api_key || '') === expected;
}

function isPhotoSyncEnabled() {
  const flag = PropertiesService.getScriptProperties().getProperty('ENABLE_PHOTO_SYNC');
  return String(flag || '').toLowerCase() === 'true';
}

function getOrCreatePhotoFolder() {
  const configuredId = PropertiesService.getScriptProperties().getProperty('PHOTO_DRIVE_FOLDER_ID');
  if (configuredId) {
    return DriveApp.getFolderById(configuredId);
  }
  const it = DriveApp.getFoldersByName(DEFAULT_PHOTO_FOLDER_NAME);
  if (it.hasNext()) {
    return it.next();
  }
  return DriveApp.createFolder(DEFAULT_PHOTO_FOLDER_NAME);
}

function ensureSheet(ss, name, headers) {
  let sh = ss.getSheetByName(name);
  if (!sh) {
    sh = ss.insertSheet(name);
    sh.appendRow(headers);
  } else if (sh.getLastRow() <= 1) {
    // Sheet has no data rows yet — refresh header row to match latest schema.
    sh.clearContents();
    sh.getRange(1, 1, 1, headers.length).setValues([headers]);
  }
  return sh;
}

function loadIdempotencyMap(idempSheet) {
  const map = new Map();
  const rows = idempSheet.getDataRange().getValues();
  for (let r = 1; r < rows.length; r++) {
    const k = String(rows[r][0] || '').trim();
    if (!k) continue;
    try {
      map.set(k, {
        hash: String(rows[r][1] || ''),
        result: JSON.parse(String(rows[r][2] || '{}'))
      });
    } catch (_) {
      // Ignore malformed historical log rows.
    }
  }
  return map;
}

function lookupIdempotency(cache, idempSheet, key, getSheetMap) {
  if (!key) return null;
  const cachedRaw = cache.get('idem_' + key);
  if (cachedRaw) {
    try {
      return JSON.parse(cachedRaw);
    } catch (_) {
      // Fall through to sheet lookup.
    }
  }
  const map = getSheetMap();
  const fromSheet = map.get(key);
  if (fromSheet) {
    cache.put('idem_' + key, JSON.stringify(fromSheet), IDEMP_CACHE_TTL_SECONDS);
    return fromSheet;
  }
  return null;
}

function saveIdempotency(cache, sheet, idempSheetMap, key, hash, result) {
  if (!key) return;
  const entry = { hash: hash, result: result };
  cache.put('idem_' + key, JSON.stringify(entry), IDEMP_CACHE_TTL_SECONDS);
  if (idempSheetMap) {
    idempSheetMap.set(key, entry);
  }
  sheet.appendRow([key, hash, JSON.stringify(result), new Date().toISOString()]);
}

function toRow(rec, version, nowIso, deviceId, key) {
  return [
    rec.id || '',
    version,
    rec.house_no || '',
    rec.moo || '',
    rec.soi || '',
    rec.road || '',
    rec.subdistrict || '',
    rec.district || '',
    rec.province || 'ขอนแก่น',
    rec.zone_code || '',
    rec.ref_code || '',
    rec.lat !== undefined && rec.lat !== null ? rec.lat : '',
    rec.lng !== undefined && rec.lng !== null ? rec.lng : '',
    rec.gps_accuracy !== undefined && rec.gps_accuracy !== null ? rec.gps_accuracy : '',
    rec.visit_status || 'PENDING_VISIT',
    rec.recipient_name || '',
    rec.recipient_role || '',
    rec.assignee || '',
    rec.note || '',
    rec.photo_drive_id || '',
    rec.deleted_at || '',
    nowIso,
    deviceId,
    key
  ];
}

function fromRow(v) {
  const obj = {};
  HEADERS.forEach(function (h, i) {
    obj[h] = v[i];
  });
  return obj;
}

function hashPayload(rec) {
  const bytes = Utilities.computeDigest(Utilities.DigestAlgorithm.SHA_256, JSON.stringify(rec));
  return bytes.map(function (b) {
    return ('0' + (b & 0xFF).toString(16)).slice(-2);
  }).join('');
}

function jsonOut(obj) {
  return ContentService.createTextOutput(JSON.stringify(obj)).setMimeType(ContentService.MimeType.JSON);
}
